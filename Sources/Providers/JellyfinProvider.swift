// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// The `MusicProvider` of a Jellyfin server
/// (albums/artists/songs/playlists/covers/search/lyrics/favorites).
/// ID namespace `jf:album:` / `jf:song:` / `jf:playlist:` / `jf:artist:`.
/// Same scheme as Subsonic's `sub:…`. Audiobooks ride `jf:book:`: one file
/// is one book, and the files of one folder fold into one (`JellyfinBookFold`).
///
/// Positions-sync: Jellyfin has no bookmark API for per-song positions, so
/// playlist continue-listening uses the LOCAL position backups only (the same
/// fallback path Subsonic uses when its bookmark API is unusable).
@MainActor
final class JellyfinProvider: AudioProvider, MusicProvider {
    static let shared = JellyfinProvider()
    private init() { reloadConfig() }
    #if DEBUG
    /// For witnesses: a provider of their own over a client of their own.
    init(client: JellyfinClient, plays: HeldPlays = HeldPlays(database: nil)) {
        self.client = client
        self.plays = plays
    }
    #endif

    private var client: JellyfinClient?
    /// The plays that wait for the server.
    private var plays = HeldPlays.app

    /// Same session caches as the Subsonic provider (Up-Next resolution,
    /// scrobble bookkeeping, artist route).
    var itemsById: [String: LibraryItem] = [:]
    var searchedArtistsById: [String: MusicArtist] = [:]
    private var songsByItemId: [String: [(id: String, start: Double)]] = [:]
    /// The song each item counted last (`ScrobbleBook`).
    private let scrobbles = ScrobbleBook.overDownloads()
    private var favoriteAlbumIds: Set<String>?
    private var playlistMosaicCache: [String: [String]] = [:]
    private var playlistArtistCache: [String: [String]] = [:]
    /// Per-track play counts of the last detail fetch, by item id.
    private var playCountsByItemId: [String: [Int?]] = [:]
    /// A folded book's tracks from the last detail fetch, each carrying the
    /// Jellyfin element behind it: the position write needs them to land the
    /// time on the running element. A single-file book has no entry here.
    private var foldedTracksByItemId: [String: [ABSAudioTrack]] = [:]
    /// The track index the last position write of a folded book landed on.
    /// The neighbours are reconciled only when it moves, not on every tick.
    private var lastWrittenTrackIndex: [String: Int] = [:]
    /// The positions of the books as the last listing read them. The listing
    /// carries `UserData` per file anyway, so the shelf gets its progress from
    /// the call it already made instead of one request per book.
    private var bookProgressByItemId: [String: BookProgress] = [:]
    /// The total each library named on its last load
    /// (`JellyfinBookFold.listingTotal`), for the pages after the first.
    private var listingTotalByLibraryId: [String: Int] = [:]
    /// How many files the last listing of each library lost for want of an id.
    private var lostFilesByLibraryId: [String: Int] = [:]
    /// One library-list request in flight at a time. The gate that decides
    /// whether this source serves audiobooks is synchronous and reads what
    /// this leaves behind.
    private var refreshingKnownLibraries = false

    func trackPlayCounts(forItemId itemId: String) -> [Int?] {
        playCountsByItemId[itemId] ?? []
    }

    var providerId: String { "jf" }
    /// Music always, audiobooks when the server reported a books library and
    /// that tab is on. Same shape as the Subsonic source, only the pair is
    /// derived from the server instead of asked of the person.
    var mediaTypes: Set<MediaType> {
        Set(MediaType.allCases.filter { AppStorageKeys.jellyfinActive(for: $0) })
    }
    /// The books library is a SERVER answer that can become a different one
    /// without this source starting or stopping to serve books, and then the
    /// ids on the shelf belong to a library nobody asks any more. Music has
    /// one library per account here, so it has nothing to tell apart.
    func servingSignature(for type: MediaType) -> String {
        type == .audiobooks ? AppStorageKeys.jellyfinBooksViewIdValue : ""
    }
    var keepsMarksOnDevice: Bool { false }
    /// A book has its place at the server; music is played again, not
    /// resumed. Switched off, nothing is asked and nothing is owed.
    func serverPlace(itemId: String) -> ServerPlace {
        guard Self.id(itemId, kind: "book") != nil else { return .notKept }
        return accessUnknown ? .unknown : client == nil ? .notKept : .kept
    }
    var capabilities: ProviderCapabilities { [.passwordLogin, .remoteSearch, .downloadable] }
    /// The token goes as the header of a stream or a download, never in its
    /// address, and only to this server (`JellyfinClient.streamAuthorization`).
    var streamAuthHeaders: [String: String] {
        client?.streamAuthorization().map { ["Authorization": $0] } ?? [:]
    }
    func streamAuthHeaders(forItemId itemId: String, to url: URL) -> [String: String]? {
        client?.streamAuthorization(for: url).map { ["Authorization": $0] } ?? [:]
    }

    var isAvailable: Bool {
        AppStorageKeys.jellyfinActive && client != nil
    }

    /// The stored sign-in could not be read (`holdsSignIn`): no client, not
    /// available, and not known to be signed out either.
    private(set) var accessUnknown: Bool = false

    /// Every return of the scene: while the sign-in could not be read, read
    /// it again; once it reads, the client is built as after a change.
    func rereadIfUnknown() {
        guard accessUnknown else { return }
        reloadConfig()
    }

    /// What the client tells: it holds because a sign-in is needed and the
    /// stored password cannot be read yet, or a sign-in ended that hold.
    /// The map shows the music as unread meanwhile (the sentence of the
    /// audiobooks), and every return of the scene reads again.
    func noteAccess(unknown: Bool) {
        guard accessUnknown != unknown else { return }
        accessUnknown = unknown
        if unknown {
            Logger.music.notice("JELLYFIN sign-in held until the device is unlocked")
        } else {
            Logger.music.notice("JELLYFIN sign-in read again after a hold")
        }
        sourcesChanged()
    }

    /// The one way this provider tells the session that its sources changed.
    private func sourcesChanged() { AppSession.shared.notifySourcesChanged() }

    /// Before a new address is stored: the access token and the user id
    /// were handed out by the stored server, and they go to no other one
    /// (`ServerAddressSwitch`). The next request signs in anew. The stored
    /// server leaves the device with it (`ServerLeaving`: its player, its
    /// rows). Answers whether anything was forgotten.
    /// Another user at the same address is another account and goes the
    /// same way (`ServerAddressSwitch.isAccountSwitch`); nil keeps the
    /// stored user. The same account at an address no longer encrypted
    /// goes `forgetAccessOnDrop`, which the form asks first.
    @discardableResult
    static func forgetAccessOnSwitch(to newURL: String, user newUser: String? = nil,
                                     player: PlayerCoordinator? = nil) -> Bool {
        let storedUser = AppStorageKeys.jellyfinUsernameValue
        guard ServerAddressSwitch.isAccountSwitch(fromAddress: AppStorageKeys.jellyfinServerURLValue, fromUser: storedUser,
                                                  toAddress: newURL, toUser: newUser ?? storedUser) else { return false }
        AppStorageKeys.setJellyfinToken("")
        let leftUser = AppStorageKeys.jellyfinUserIdValue
        AppStorageKeys.jellyfinUserIdValue = ""
        if NamedMove.begins(.jellyfin, to: newURL, user: newUser ?? storedUser, id: leftUser) { return true }
        HeldPlays.app.forget(service: heldPlays)
        MusicAccountSwitch.generation += 1
        ServerLeaving.endPlayer(ItemNamespace.isJellyfin, replaced: true, player: player)
        // The places kept on the device wait for whoever leaves.
        let leaving = AccountStamp.now(.jellyfin)
        if let leaving {
            // The same user may sign in at another address: found by the id.
            AddressMoves(defaults: AppStorageKeys.store).leaves(leaving, id: leftUser)
            let places = HeldStands(defaults: AppStorageKeys.store)
            places.takeLastTitles(from: leaving, playing: nil, owns: ItemNamespace.isJellyfin)
            places.take(from: leaving, playing: nil, owns: ItemNamespace.isJellyfin)
        }
        // Another user at the same address: the stands the user before
        // queued there stay theirs and are not written into the new account.
        let former = AppStorageKeys.jellyfinServerURLValue
        ServerLeaving.forgetConsent(former, for: newURL)
        let userOnly = !ServerAddressSwitch.isSwitch(from: former, to: newURL)
        // Held at once, before the new account's access is stored: no
        // stand of the user before goes out with it, also after an end of
        // the app before the forget.
        let queue = SyncQueue.shared
        if userOnly { queue.holdForSwitch(server: former, toUser: newUser ?? storedUser) }
        Task {
            await ServerLeaving.forget(ItemNamespace.isJellyfin, covers: .jellyfin, replaced: true, player: player)
            if userOnly {
                await queue.forgetPending(onServer: former, leaving: leaving)
                queue.release(server: former)
            }
            await DownloadManager.shared.forgetPlaces(of: ItemNamespace.isJellyfin)
        }
        Logger.music.notice("JELLYFIN account switch: the access of the stored account is forgotten")
        return true
    }

    /// What was written under the address the server moved from is of now.
    static func followNamedMove() {
        NamedMove.follow(.jellyfin, address: AppStorageKeys.jellyfinServerURLValue, user: AppStorageKeys.jellyfinUsernameValue, plays: heldPlays)
    }

    /// Before a new address is stored: the same server, no longer encrypted
    /// (`ServerAddressSwitch.dropsEncryption`). The token and the user id it
    /// handed out under https would ride in clear text in every request, so
    /// they are forgotten and the next request signs in anew with a password
    /// the person typed for the plain address. Nothing leaves the device: it
    /// is the same server, its rows and pages stay.
    @discardableResult
    static func forgetAccessOnDrop(to newURL: String) -> Bool {
        guard ServerAddressSwitch.dropsEncryption(from: AppStorageKeys.jellyfinServerURLValue, to: newURL) else { return false }
        AppStorageKeys.setJellyfinToken("")
        AppStorageKeys.jellyfinUserIdValue = ""
        Logger.music.notice("JELLYFIN address drops encryption: the stored access is forgotten")
        return true
    }

    /// Before a new address is stored: on a switch the stored password and
    /// token go with the stored server and are forgotten; the field's text is
    /// kept only when the person typed another one for the new server.
    static func passwordAfterAddress(_ newURL: String, user newUser: String? = nil, typed: String, isTyped: Bool = false) -> String {
        let storedUser = AppStorageKeys.jellyfinUsernameValue
        let after = ServerAddressSwitch.password(typed: typed, stored: AppStorageKeys.jellyfinStoredPassword,
                                                 from: AppStorageKeys.jellyfinServerURLValue, to: newURL,
                                                 fromUser: storedUser, toUser: newUser ?? storedUser, isTyped: isTyped)
        if after.forgetsStored {
            AppStorageKeys.setJellyfinPassword("")
            AppStorageKeys.setJellyfinToken("")
            Logger.music.notice("JELLYFIN address switch: the password of the stored server is forgotten")
        }
        return after.field
    }

    /// A client for a Quick Connect sign-in at `address`: no user, no
    /// password, no token of the stored account. Nil while the device id
    /// reads nowhere.
    static func quickConnectClient(address: String) -> JellyfinClient? {
        guard let deviceId = AppStorageKeys.jellyfinDeviceIdValue else { return nil }
        return JellyfinClient(serverURL: address, username: "", password: nil,
                              deviceId: deviceId, accessToken: nil, userId: nil)
    }

    /// Trades an approved Quick Connect secret and keeps the account. The
    /// address and the server's name for the user go through `keep`, the
    /// page's one way to store an account, so another account than the
    /// stored one goes the way of any account switch, its password with
    /// it; then the token goes to the keychain and the user id is kept.
    /// nil when it is kept, else the sentence. `trade` is a seam for the
    /// witness of an answer that comes after a cancel.
    static func finishQuickConnect(client: JellyfinClient, secret: Secret,
                                   trade: (JellyfinClient, Secret) async throws -> (token: Secret, userId: String, userName: String)
                                       = { try await $0.signIn(quickConnectSecret: $1) },
                                   keep: (_ userName: String) -> Void) async -> String? {
        let signed: (token: Secret, userId: String, userName: String)
        do {
            signed = try await trade(client, secret)
        } catch {
            return ErrorSentence.of(error)
        }
        // Cancelled or left while the answer was on its way: it keeps nothing.
        guard !Task.isCancelled else {
            Logger.music.notice("JELLYFIN quick connect answer kept nothing: cancelled while it ran")
            return ErrorSentence.of(CancellationError())
        }
        keep(signed.userName)
        // The page kept another account: its keychain would not let go of the
        // access before. This token belongs to none that is stored.
        guard !ServerAddressSwitch.isAccountSwitch(fromAddress: AppStorageKeys.jellyfinServerURLValue,
                                                   fromUser: AppStorageKeys.jellyfinUsernameValue,
                                                   toAddress: client.serverURL, toUser: signed.userName) else {
            return FormSecret.jellyfin.notStoredSentence ?? ErrorSentence.notStored(status: nil)
        }
        storeToken(signed.token)
        AppStorageKeys.jellyfinUserIdValue = signed.userId
        // The new configuration gives the places back.
        _ = AddressMoves(defaults: AppStorageKeys.store).jellyfinSignedIn()
        shared.reloadConfig()
        return nil
    }

    /// The door of the token into the keychain after a sign-in, for both
    /// ways (by name and by Quick Connect). Writes stay strings. A token the
    /// keychain did not take is said by the form (`sayNotStored` reads the
    /// failed key); the client signs in with the password next time.
    private static func storeToken(_ token: Secret) {
        if !AppStorageKeys.setJellyfinToken(token.reveal()) {
            Logger.music.error("JELLYFIN token not kept by the keychain")
        }
    }

    /// Whether the stored sign-in cannot be used yet (the device not
    /// unlocked since it started): an unreadable access token holds, also
    /// with a readable password, so no silent sign-in starts; without a
    /// token, an unreadable password holds. A readable token is used, and
    /// an unknown password beside it only holds once the server refuses the
    /// token (`JellyfinError.accessUnknown`). Parts never stored hold nothing.
    static func holdsSignIn(read: (String) -> KeychainRead = { KeychainStore.read(forKey: $0) }) -> Bool {
        switch read(KeychainKey.jellyfinToken) {
        case .unreadable: return true
        case .value: return false
        // A token that does not decode is no token, as today: reading again
        // would not change it.
        case .missing, .undecodable: return read(KeychainKey.jellyfinPassword) == .unreadable
        }
    }

    /// The client the stored settings describe: address, user, password and
    /// the access the server handed out, if any is kept. A fresh sign-in is
    /// kept only while its server is still the stored one: a client of the
    /// former server lives on in running tasks after a switch, and the
    /// access it gets there must not reach the next client. Nil while the
    /// device id reads nowhere: a new one would be a new device.
    static func storedClient() -> JellyfinClient? {
        guard let deviceId = AppStorageKeys.jellyfinDeviceIdValue else { return nil }
        let builtFor = AppStorageKeys.jellyfinServerURLValue
        let builtUser = AppStorageKeys.jellyfinUsernameValue
        let client = JellyfinClient(
            serverURL: builtFor,
            username: builtUser,
            password: AppStorageKeys.jellyfinStoredPassword,
            deviceId: deviceId,
            accessToken: AppStorageKeys.jellyfinStoredToken.flatMap { $0.isEmpty ? nil : $0 },
            userId: AppStorageKeys.jellyfinUserIdValue.isEmpty ? nil : AppStorageKeys.jellyfinUserIdValue,
            passwordUnknown: KeychainStore.read(forKey: KeychainKey.jellyfinPassword) == .unreadable,
            rereadPassword: {
                // The password kept now may be the next account's: a client
                // of the one before never signs in with it.
                guard !ServerAddressSwitch.isAccountSwitch(fromAddress: builtFor, fromUser: builtUser,
                                                           toAddress: AppStorageKeys.jellyfinServerURLValue,
                                                           toUser: AppStorageKeys.jellyfinUsernameValue) else { return .missing }
                return KeychainStore.read(forKey: KeychainKey.jellyfinPassword)
            })
        client.onTokenRefresh = { token, userId in
            guard !ServerAddressSwitch.isAccountSwitch(fromAddress: builtFor, fromUser: builtUser,
                                                       toAddress: AppStorageKeys.jellyfinServerURLValue,
                                                       toUser: AppStorageKeys.jellyfinUsernameValue),
                  // A token signed in under https stays behind when the
                  // address became plain: kept, it would ride in clear text.
                  !ServerAddressSwitch.dropsEncryption(from: builtFor, to: AppStorageKeys.jellyfinServerURLValue) else {
                Logger.music.notice("JELLYFIN sign-in of a former account not kept")
                return
            }
            storeToken(token)
            AppStorageKeys.jellyfinUserIdValue = userId
            if AddressMoves(defaults: AppStorageKeys.store).jellyfinSignedIn() {
                Logger.music.notice("JELLYFIN the same user under a new address: the places kept here go on there")
                shared.sourcesChanged()
            }
            shared.noteAccess(unknown: false)
        }
        client.onAccessUnknown = { shared.noteAccess(unknown: true) }
        return client
    }

    /// Rebuild the client from the stored settings (nil when the source is
    /// not effectively active, so ALL calls stop).
    func reloadConfig() {
        Self.followNamedMove()
        let configured = AppStorageKeys.jellyfinActive && !AppStorageKeys.jellyfinServerURLValue.isEmpty
        // Unknown never becomes empty: a sign-in that cannot be read yet
        // holds the client instead of signing in with what is readable.
        accessUnknown = configured && Self.holdsSignIn()
        if accessUnknown {
            client = nil
            Logger.music.notice("JELLYFIN sign-in unreadable until the device is unlocked: no client, nothing asked")
        } else if configured, let client = Self.storedClient() {
            self.client = client
        } else if configured {
            // The device id reads nowhere yet: held like an unreadable sign-in.
            accessUnknown = true
            client = nil
            Logger.music.notice("JELLYFIN device id unreadable until the device is unlocked: no client, nothing asked")
        } else {
            client = nil
        }
        // The favorites, the songs of a title, the play counts and the
        // pictures of the playlists belong to the server they were learned
        // from; before, they survived a change of server or account.
        favoriteAlbumIds = nil
        songsByItemId = [:]
        takeAccount(server: AppStorageKeys.jellyfinServerURLValue, user: AppStorageKeys.jellyfinUsernameValue)
        playCountsByItemId = [:]
        playlistMosaicCache = [:]
        playlistArtistCache = [:]
        forgetRowsOfAnotherAccount()
        Logger.music.notice("jellyfin config reloaded (active=\(AppStorageKeys.jellyfinActive), client=\(self.client != nil))")
        sourcesChanged()
        Task { await refreshKnownLibraries() }
    }

    /// The account the rows seen in this run belong to.
    private var rowsAccount: String?

    /// The titles, artists and book stands seen in this run answer the queue
    /// and the search without the server. They stay through a reload of the
    /// settings and go with their account.
    private func forgetRowsOfAnotherAccount() {
        let account = ScrobbleBook.account(server: AppStorageKeys.jellyfinServerURLValue, user: AppStorageKeys.jellyfinUsernameValue)
        defer { rowsAccount = account }
        guard let rowsAccount, rowsAccount != account else { return }
        itemsById = [:]
        searchedArtistsById = [:]
        bookProgressByItemId = [:]
        foldedTracksByItemId = [:]
        lastWrittenTrackIndex = [:]
        listingTotalByLibraryId = [:]
        lostFilesByLibraryId = [:]
        booksReadNow = false
        playlistsSeen = []
    }

    /// Whether what a question of `account` brought may be remembered: the
    /// account can change while the server answers. The answer itself goes
    /// to its caller either way.
    private func remembers(_ account: String?) -> Bool { account == rowsAccount }

    /// What plays keeps its songs and its counts through a reload of the
    /// settings; only another account ends them.
    func takeAccount(server: String, user: String) {
        let account = ScrobbleBook.account(server: server, user: user)
        let goesOn = scrobbles.account.map { AddressMoves(defaults: AppStorageKeys.store).isGoneOn(from: $0, to: account) } ?? false
        scrobbles.take(account: account, goesOn: goesOn)
    }

    func notePlaybackStarted(itemId: String) {
        scrobbles.starts(itemId, songs: songsByItemId[itemId])
    }

    /// Ask the server which libraries it has and remember whether one of them
    /// holds books. The activation gate is synchronous, so the answer has to
    /// stand there before anyone asks; every rebuilt client refreshes it, and
    /// a books library that appears or disappears on the server moves the tab
    /// on the next start or toggle.
    func refreshKnownLibraries() async {
        guard let client, !refreshingKnownLibraries else { return }
        refreshingKnownLibraries = true
        defer { refreshingKnownLibraries = false }
        // bearable, because a failure leaves the last measured answer standing and the next start asks again
        guard let views = try? await client.views() else {
            Logger.music.notice("jellyfin libraries not readable, keeping the last known answer")
            return
        }
        // The client changed while it asked: its answer is not the new
        // server's, and the run for the new client found the latch and
        // returned, so it asks again once this one ends. Before, the old
        // client's books library was written for the new server.
        guard self.client === client else {
            Logger.music.notice("jellyfin libraries answer of a former client not kept, asked again")
            Task { await self.refreshKnownLibraries() }
            return
        }
        let booksViewId = Self.booksView(in: views)?.id ?? ""
        guard booksViewId != AppStorageKeys.jellyfinBooksViewIdValue else { return }
        AppStorageKeys.jellyfinBooksViewIdValue = booksViewId
        Logger.music.notice("jellyfin books library \(booksViewId.isEmpty ? "gone" : "found", privacy: .public)")
        sourcesChanged()
    }

    func reconnectIfNeeded() {
        if !isAvailable, AppStorageKeys.jellyfinEnabledValue { reloadConfig() }
    }

    func testConnection() async -> String? {
        reloadConfig()
        // The cause that really holds, not a list of three. The rule is the
        // same one the page's button asks, so both say the same thing.
        // Jellyfin always serves music (the kinds come from the server's
        // named libraries), so it cannot be set to serve nothing.
        if let missing = SourceReadiness.missing(active: AppStorageKeys.jellyfinActive,
                                            sourceEnabled: AppStorageKeys.jellyfinEnabledValue,
                                                 servesAnything: true,
                                                 address: AppStorageKeys.jellyfinServerURLValue,
                                                 username: AppStorageKeys.jellyfinUsernameValue) {
            return missing.sentence
        }
        guard let client else { return SourceReadiness.address.sentence }
        return await client.testConnection()
    }

    let librarySynced = PassthroughSubject<Void, Never>()
    var historyStore: any SyncHistoryStoring = SyncHistoryStore.shared

    /// Visible library refresh (sync parity with the other sources).
    func syncLibraryNow() async -> String? {
        guard let client else {
            Logger.music.error("jellyfin sync pressed but no client (URL/user missing)")
            return (SourceReadiness.missing(active: AppStorageKeys.jellyfinActive,
                                            sourceEnabled: AppStorageKeys.jellyfinEnabledValue,
                                            servesAnything: true,
                                            address: AppStorageKeys.jellyfinServerURLValue,
                                            username: AppStorageKeys.jellyfinUsernameValue)
                    ?? .address).sentence
        }
        let started = Date()
        let account = rowsAccount
        await refreshKnownLibraries()
        do {
            let albums = try await client.wholeAlbumList()
            remember(albums.map(Self.libraryItem(fromAlbum:)), of: account)
            historyStore.append(SyncHistory.entry(
                service: .music, direction: .down,
                counters: [.init(key: .albumsUpdated, value: albums.count)],
                duration: Date().timeIntervalSince(started),
                deviceId: SyncHistoryStore.entryDeviceId, startedAt: started))
            Logger.music.notice("jellyfin sync ok: \(albums.count) albums")
            librarySynced.send()
            return nil
        } catch {
            let message = ErrorSentence.of(error)
            historyStore.append(SyncHistory.entry(
                service: .music, direction: .down, counters: [],
                duration: Date().timeIntervalSince(started), error: message,
                deviceId: SyncHistoryStore.entryDeviceId, startedAt: started))
            Logger.music.error("jellyfin sync failed: \(message, privacy: .public)")
            return message
        }
    }

    // MARK: - Library (AudioProvider)

    /// The music library is always there (this source IS the music
    /// source); an audiobook library appears only when the server actually has
    /// one. A books library is a plugin-side setup, not a given. Libraries
    /// that cannot be read throw: they are no server without audiobooks.
    func fetchLibraries() async throws -> [ABSLibrary] {
        var libraries = [ABSLibrary(id: "jf", name: String(localized: "Music"), mediaType: "music")]
        if let client, let books = Self.booksView(in: try await client.views()) {
            libraries.append(ABSLibrary(id: Self.libraryId(booksViewId: books.id),
                                        name: books.name ?? String(localized: "Audiobooks"),
                                        mediaType: "book"))
        }
        return libraries
    }

    /// The library as one page. A listing that lost files names a total
    /// above its books (`JellyfinBookFold.listingTotal`); the pages after the
    /// first are empty, so such a load stops short of it and is not whole.
    func fetchLibraryItemsPage(libraryId: String, limit: Int, page: Int) async throws
        -> (items: [LibraryItem], total: Int) {
        guard page == 0 else { return ([], listingTotalByLibraryId[libraryId] ?? 0) }
        let account = rowsAccount
        let all = try await fetchLibraryItems(libraryId: libraryId)
        // What was lost is noted per account: the listing of a former one
        // is never whole.
        let lost = remembers(account) ? lostFilesByLibraryId[libraryId] ?? 0 : 1
        let total = JellyfinBookFold.listingTotal(books: all.count, lostFiles: lost)
        if remembers(account) { listingTotalByLibraryId[libraryId] = total }
        return (all, total)
    }

    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] {
        guard let client else { return [] }
        let account = rowsAccount
        lostFilesByLibraryId[libraryId] = 0
        if let viewId = Self.booksViewId(fromLibraryId: libraryId) {
            let listing = try await client.audioBooks(parentId: viewId)
            let files = listing.items
            if remembers(account) { lostFilesByLibraryId[libraryId] = listing.lost }
            if listing.lost > 0 {
                Logger.music.notice("JELLYFIN library listing lost \(listing.lost) files without an id: not whole")
            }
            // A listing without folders is one the fold cannot see; said
            // out loud, because it would otherwise do nothing in silence.
            if JellyfinBookFold.isBlind(files) {
                Logger.music.error("JELLYFIN fold blind: no element carries ParentId, listing fields=\(JellyfinClient.bookFields, privacy: .public) elements=\(files.count)")
            }
            // One call for every folder's name, not one per book.
            // bearable, because the folder name is only the fallback for the title and the list stands without it
            let folders = (try? await client.audioBookFolders(parentId: viewId)) ?? []
            let folderNames = Dictionary(folders.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            let groups = JellyfinBookFold.fold(files)
            for group in groups where group.isFolded && JellyfinBookFold.lacksIndex(group.elements) {
                Logger.music.notice("JELLYFIN book fold: folder without track numbers, ordered by name book=\(group.rawId, privacy: .private(mask: .hash)) files=\(group.elements.count)")
            }
            for (folder, count) in JellyfinBookFold.untaggedFolders(files) {
                Logger.music.notice("JELLYFIN book fold: folder with untagged files left as single books folder=\(folder, privacy: .private(mask: .hash)) files=\(count)")
            }
            let items = remember(groups.map { group in
                group.isFolded
                    ? Self.libraryItem(fromFolded: group, folderName: folderNames[group.rawId] ?? nil)
                    : Self.libraryItem(fromBook: group.elements[0])
            }, of: account)
            guard remembers(account) else { return items }
            // The listing already carries every file's UserData, so the shelf
            // reads its positions from it instead of asking per book.
            bookProgressByItemId = Dictionary(
                zip(items.map(\.id), groups).compactMap { id, group in
                    Self.bookProgress(for: group).map { (id, $0) }
                }, uniquingKeysWith: { _, last in last })
            return items
        }
        let albums = try await client.wholeAlbumList()
        historyStore.noteChecked(.music)
        return remember(albums.map(Self.libraryItem(fromAlbum:)), of: account)
    }

    /// Everything this source holds for a type. The default would ask for the
    /// provider's own slug, and that answer is the music library; the books of
    /// this server live behind their own library id, which only this source
    /// knows. Nothing is served for a type the gate says no to.
    func fetchLibraryItems(for type: MediaType) async throws -> [LibraryItem] {
        guard AppStorageKeys.jellyfinActive(for: type) else { return [] }
        switch type {
        case .audiobooks:
            let viewId = AppStorageKeys.jellyfinBooksViewIdValue
            guard !viewId.isEmpty else { return [] }
            return try await fetchLibraryItems(libraryId: Self.libraryId(booksViewId: viewId))
        case .music:
            return try await fetchLibraryItems(libraryId: providerId)
        default:
            return []
        }
    }

    /// The shelf position of one book, folded or single, read from the
    /// `UserData` the listing carries anyway. Pure, so a witness can drive it
    /// with the payload the server answered. The fold decides what finished
    /// means (every file played), not a comparison against the duration.
    nonisolated static func bookProgress(for group: JellyfinBookFold.Group) -> BookProgress? {
        let (tracks, _, total) = tracksAndChapters(from: group.elements)
        guard total > 0,
              let read = JellyfinBookFold.position(elements: group.elements, tracks: tracks, total: total)
        else { return nil }
        let lastUpdate = standMs(group.elements.map(\.userData)) ?? 0
        return BookProgress(fraction: min(max(read.currentTime / total, 0), 1),
                            isFinished: read.isFinished,
                            lastUpdate: lastUpdate,
                            currentTime: read.currentTime)
    }

    /// The detail of a folded book: the files of the folder that carry the
    /// album behind the id's hash, as tracks in order, one position for the
    /// whole. The folder's own name is the title's fallback behind the tag.
    private func foldedBookDetail(itemId: String, folderId: String, albumHash: String) async throws -> LibraryItemDetail {
        guard let client else { throw JellyfinClient.JellyfinError.network }
        let account = rowsAccount
        guard let folder = try await client.item(id: folderId), folder.type == "Folder" else {
            throw JellyfinClient.JellyfinError.decoding
        }
        let listing = try await client.audioBooks(parentId: folderId)
        // A file of the folder came without an id: the book is not shown,
        // with the sentence of a book that does not load, rather than with
        // its parts shifted under a kept position.
        guard JellyfinBookFold.mayShow(lostFiles: listing.lost) else {
            Logger.music.notice("JELLYFIN book not shown: \(listing.lost) files of its folder came without an id")
            throw JellyfinClient.JellyfinError.decoding
        }
        let elements = JellyfinBookFold.ordered(listing.items
            .filter { JellyfinBookFold.albumHash($0.album ?? "") == albumHash })
        guard !elements.isEmpty else { throw JellyfinClient.JellyfinError.decoding }
        let (tracks, chapters, total) = Self.tracksAndChapters(from: elements)
        let first = elements[0]
        let media = LibraryItemMedia(
            metadata: LibraryItemMetadata(
                title: JellyfinBookFold.title(of: elements, folderName: folder.name),
                authorName: JellyfinBookFold.author(of: elements),
                narratorName: nil, seriesName: nil,
                genres: first.genres?.isEmpty == false ? first.genres : nil,
                publishedYear: first.productionYear.map { LenientString(String($0)) },
                description: first.overview),
            duration: total, chapters: chapters, tracks: tracks)
        if remembers(account) {
            itemsById[itemId] = LibraryItem(id: itemId, media: media,
                                            addedAt: Self.epochMs(fromJFDate: first.dateCreated))
            foldedTracksByItemId[itemId] = tracks
            // A fresh detail forgets where the last write landed, so the first
            // write after it reconciles the neighbours once.
            lastWrittenTrackIndex[itemId] = nil
        }
        let read = JellyfinBookFold.position(elements: elements, tracks: tracks, total: total)
        return LibraryItemDetail(
            id: itemId, media: media,
            userMediaProgress: read.map { state in
                MediaProgress(currentTime: state.currentTime, duration: total,
                              progress: total > 0 ? state.currentTime / total : 0,
                              isFinished: state.isFinished,
                              lastUpdate: Self.standMs(elements.map(\.userData)))
            })
    }

    /// The position of a folded book lands on the running file at its inner
    /// position. The neighbours are reconciled when the running file moves
    /// (forward, or by a seek either way): the files before it played, the
    /// ones after it at zero, so the server and a second device read one
    /// place. On a plain tick inside a file only that file is written. The
    /// mark is the one of `account`: once another one is signed in, the
    /// neighbours are written without it and nothing is noted.
    private func writeFoldedPosition(itemId: String, tracks: [ABSAudioTrack], currentTime: Double,
                                     duration: Double, isFinished: Bool, of account: String?,
                                     with client: JellyfinClient) async throws {
        let plan = JellyfinBookFold.writePlan(currentTime: currentTime, tracks: tracks, total: duration)
        try await client.setPlaybackPosition(itemId: tracks[plan.index].contentUrl,
                                             seconds: plan.withinTrack, isFinished: isFinished)
        let mark = remembers(account) ? lastWrittenTrackIndex[itemId] : nil
        guard JellyfinBookFold.shouldReconcileNeighbours(mark: mark, planned: plan.index)
        else { return }
        var failed = 0
        for (index, track) in tracks.enumerated() where index != plan.index {
            do {
                try await client.setPlaybackPosition(itemId: track.contentUrl, seconds: 0,
                                                     isFinished: index < plan.index)
            } catch {
                // The running file is written above, so nothing is lost
                // here; but a neighbour that failed must not be booked as
                // reconciled, or a second device reads the book at the
                // wrong place until the track moves again. The mark below
                // stays empty, and the next write tries the neighbours again.
                failed += 1
                Logger.music.notice("JELLYFIN folded neighbour write failed track=\(index) reason=\(FailureReason.of(error), privacy: .public); reconciled again at the next write")
            }
        }
        guard remembers(account) else { return }
        lastWrittenTrackIndex[itemId] = JellyfinBookFold.markAfterNeighbours(planned: plan.index, failed: failed)
    }

    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
        guard let client else { throw JellyfinClient.JellyfinError.network }
        let account = rowsAccount
        let songs: [JFItem]
        let title: String?
        let artist: String?
        let genre: String?
        var year: Int?
        var namesNoTitles = false
        if let albumId = Self.id(itemId, kind: "album") {
            songs = try await client.albumSongs(albumId: albumId)
            // Without the album's own entry the songs still play; its facts
            // stay the ones seen before, never none.
            let album = await IndexRunLine.measured("album", id: albumId) { try await client.item(id: albumId) } ?? nil
            let seen = remembers(account) ? itemsById[itemId]?.media?.metadata : nil
            title = album?.name ?? seen?.title ?? songs.first?.album
            artist = album?.albumArtist ?? seen?.authorName ?? songs.first?.albumArtist
            genre = album?.genres?.first ?? seen?.genres?.first
            year = album?.productionYear ?? seen?.publishedYear.flatMap { Int($0.value) }
        } else if let playlistId = Self.id(itemId, kind: "playlist") {
            let listing = try await client.playlistListing(playlistId: playlistId)
            songs = listing.items ?? []
            namesNoTitles = DetailLoadPlan.namesNoTitles(count: listing.totalRecordCount, listed: songs.count,
                                                         dropped: listing.itemsDropped)
            let pl = await IndexRunLine.measured("playlist", id: playlistId) { try await client.item(id: playlistId) } ?? nil
            title = pl?.name ?? (remembers(account) ? itemsById[itemId]?.media?.metadata?.title : nil)
            artist = nil; genre = nil
        } else if let bookId = Self.id(itemId, kind: "book") {
            // A folded id names a folder and an album; anything else is the
            // single-file book of before, and a folder under such an id is
            // not a book.
            if let folded = JellyfinBookFold.parseFoldedRawId(bookId) {
                return try await foldedBookDetail(itemId: itemId, folderId: folded.parentId,
                                                  albumHash: folded.albumHash)
            }
            guard let book = try await client.item(id: bookId), book.type != "Folder" else {
                throw JellyfinClient.JellyfinError.decoding
            }
            // ONE file, no chapters. And the server's own reading
            // position travels back with it, over the measured road.
            let duration = Self.seconds(fromTicks: book.runTimeTicks)
            let tracks = [ABSAudioTrack(index: 0, startOffset: 0, duration: duration,
                                        contentUrl: bookId, metadata: nil)]
            let media = LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: book.name, authorName: book.albumArtist ?? book.artists?.first,
                    narratorName: nil, seriesName: nil,
                    genres: book.genres?.isEmpty == false ? book.genres : nil,
                    publishedYear: book.productionYear.map { LenientString(String($0)) },
                    description: book.overview),
                duration: duration, chapters: nil, tracks: tracks)
            remember([LibraryItem(id: itemId, media: media, addedAt: nil)], of: account)
            // The one rule of the shelf and of a folded book: a book marked
            // played elsewhere is finished, also without a position.
            let read = JellyfinBookFold.position(elements: [book], tracks: tracks, total: duration ?? 0)
            return LibraryItemDetail(
                id: itemId, media: media,
                userMediaProgress: read.map { state in
                    MediaProgress(
                        currentTime: state.currentTime, duration: duration,
                        progress: duration.map { $0 > 0 ? state.currentTime / $0 : 0 },
                        isFinished: state.isFinished,
                        lastUpdate: Self.standMs([book.userData]))
                })
        } else if let songId = Self.id(itemId, kind: "song"), let song = try await client.item(id: songId) {
            songs = [song]; title = song.name; artist = song.artists?.first; genre = nil
        } else {
            throw JellyfinClient.JellyfinError.decoding
        }
        let (tracks, chapters, total) = Self.tracksAndChapters(from: songs)
        if remembers(account) {
            songsByItemId[itemId] = tracks.map { ($0.contentUrl, $0.startOffset ?? 0) }
            // Per-track play counts (UserData.PlayCount) for the client-side
            // "Top Songs" ranking.
            playCountsByItemId[itemId] = songs.map { $0.userData?.playCount }
        }
        let media = LibraryItemMedia(
            metadata: LibraryItemMetadata(
                title: title, authorName: artist, narratorName: nil,
                seriesName: nil, genres: genre.map { [$0] },
                publishedYear: year.map { LenientString(String($0)) },
                description: nil
            ),
            duration: total, chapters: chapters, tracks: tracks
        )
        remember([LibraryItem(id: itemId, media: media, addedAt: nil)], of: account)
        return LibraryItemDetail(id: itemId, media: media, userMediaProgress: nil, namesNoTitles: namesNoTitles)
    }

    /// The items stay by their id; `account` is the one that was asked.
    @discardableResult
    private func remember(_ items: [LibraryItem], of account: String?) -> [LibraryItem] {
        guard remembers(account) else { return items }
        for item in items { itemsById[item.id] = item }
        return items
    }

    func libraryItem(forId itemId: String) -> LibraryItem? { itemsById[itemId] }

    var cachedAlbumItems: [LibraryItem] {
        itemsById.values.filter { Self.id($0.id, kind: "album") != nil }
    }

    // MARK: - Media URLs

    func coverURL(forItemId itemId: String) -> URL? {
        guard let client, let imageId = Self.imageItemId(forItemId: itemId) else { return nil }
        return client.imageURL(itemId: imageId, maxWidth: 600)
    }

    /// The access a picture of the server is asked with; nil for any other
    /// address and without a client.
    func imageAuthorization(for url: URL) -> String? { client?.imageAuthorization(for: url) }

    /// The Jellyfin id whose primary image is an item's cover. A folded
    /// book's cover is its folder's (Jellyfin fills it from the files); a
    /// single-file book's is the file's; every other item is its own id.
    /// Pure, so the witness holds the same function the cover call uses.
    nonisolated static func imageItemId(forItemId itemId: String) -> String? {
        guard let raw = rawId(itemId) else { return nil }
        return JellyfinBookFold.serverId(for: raw)
    }

    func streamURL(forContentPath contentPath: String) -> URL? {
        client?.streamURL(songId: contentPath)
    }

    func coverURL(coverArtId: String, size: Int) -> URL? {
        client?.imageURL(itemId: coverArtId, maxWidth: size)
    }

    // MARK: - Albums

    /// The neutral shelf → Jellyfin SortBy/SortOrder mapping.
    nonisolated static func shelfSort(for shelf: MusicShelf) -> (by: String, order: String) {
        switch shelf {
        case .newest: return ("DateCreated", "Descending")
        case .frequent: return ("PlayCount", "Descending")
        case .recent: return ("DatePlayed", "Descending")
        case .byArtist: return ("AlbumArtist,SortName", "Ascending")
        case .alphabetical: return ("SortName", "Ascending")
        }
    }

    func albumShelf(shelf: MusicShelf, size: Int) async throws -> [LibraryItem] {
        guard let client else { return [] }
        let account = rowsAccount
        let sort = Self.shelfSort(for: shelf)
        let albums = try await client.albums(sortBy: sort.by, sortOrder: sort.order, limit: size)
        return remember(albums.map(Self.libraryItem(fromAlbum:)), of: account)
    }

    func albumPage(sort: MusicSortOption, offset: Int, size: Int) async throws -> MusicPage<LibraryItem> {
        guard let client else { return [] }
        let account = rowsAccount
        let mapped = Self.shelfSort(for: sort.shelf)
        let page = try await client.albumsCounted(sortBy: mapped.by, sortOrder: mapped.order,
                                                  startIndex: offset, limit: size)
        return MusicPage(items: remember(page.items.map(Self.libraryItem(fromAlbum:)), of: account), received: page.received)
    }

    func albumInfo(itemId: String) async -> MusicAlbumInfo? {
        guard let client, let albumId = Self.id(itemId, kind: "album"),
              let album = await IndexRunLine.measured("albumInfo", id: albumId, { try await client.item(id: albumId) }) ?? nil
        else { return nil }
        // Jellyfin exposes no MusicBrainz id on the item by default. Notes only.
        guard let overview = album.overview, !overview.isEmpty else { return nil }
        return MusicAlbumInfo(notes: overview, musicBrainzId: nil)
    }

    func album(ofSong songItemId: String) async throws -> LibraryItem? {
        guard let songId = Self.id(songItemId, kind: "song") else { return nil }
        guard let client else { throw JellyfinClient.JellyfinError.network }
        return try await client.item(id: songId).flatMap(Self.album(naming:))
    }

    /// The album a song names, as far as the song knows it; nil for a song
    /// without one.
    static func album(naming song: JFItem) -> LibraryItem? {
        guard let albumId = song.albumId else { return nil }
        return LibraryItem(
            id: Self.itemId(albumId: albumId),
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: song.album, authorName: song.albumArtist, narratorName: nil,
                    seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                duration: nil, chapters: nil, tracks: nil),
            addedAt: nil)
    }

    // MARK: - Artists

    func allArtists() async throws -> [MusicArtist] {
        guard let client else { return [] }
        return try await client.artists().map(Self.domainArtist)
    }

    func artistAlbums(artistId: String) async throws -> [LibraryItem] {
        guard let client else { return [] }
        let account = rowsAccount
        return remember(try await client.artistAlbums(artistId: artistId).map(Self.libraryItem(fromAlbum:)), of: account)
    }

    func artist(forId id: String) -> MusicArtist? { searchedArtistsById[id] }

    func cacheSearchedArtist(_ artist: MusicArtist) { searchedArtistsById[artist.id] = artist }

    func artistInfo(artistId: String) async -> MusicArtistInfo? {
        guard let client, let item = await IndexRunLine.measured("artistInfo", id: artistId, {
            try await client.item(id: artistId)
        }) ?? nil else { return nil }
        let bio = (item.overview?.isEmpty == false) ? item.overview : nil
        let image = client.imageURL(itemId: artistId, maxWidth: 600)
        guard bio != nil || image != nil else { return nil }
        // Similar artists: no cheap Jellyfin equivalent in scope. Empty is
        // normal, the section simply doesn't appear.
        return MusicArtistInfo(biography: bio, imageURL: image, similarArtistNames: [], musicBrainzId: nil)
    }

    func topSongs(artistId: String, count: Int) async -> [MusicTopSong] {
        let account = rowsAccount
        guard let client, let songs = await IndexRunLine.measured("topSongs", id: artistId, {
            try await client.topSongs(artistId: artistId, limit: count)
        }) else { return [] }
        let result = songs.map { MusicTopSong(item: Self.songItem(from: $0), albumName: $0.album) }
        remember(result.map(\.item), of: account)
        return result
    }

    func songPage(offset: Int, size: Int, sort: MusicSortOption) async throws -> MusicPage<MusicTopSong> {
        guard let client else { return [] }
        let account = rowsAccount
        let (sortBy, sortOrder) = Self.songSort(sort)
        let page = try await client.songsCounted(startIndex: offset, limit: size, sortBy: sortBy, sortOrder: sortOrder)
        let result = Self.songPage(from: page.items, sort: sort)
        remember(result.map(\.item), of: account)
        return MusicPage(items: result, received: page.received)
    }

    /// The server's sort for each order `SongOrder` knows, key by key with
    /// its own direction, the title last and ascending like the tie there.
    /// `Name`, not `SortName`: a song's `SortName` is "disc - track - name"
    /// (measured), so it ordered by track number.
    nonisolated static func songSort(_ sort: MusicSortOption) -> (sortBy: String, sortOrder: String) {
        switch sort {
        case .nameAZ: return ("Name", "Ascending")
        case .kuenstler: return ("Artist,Name", "Ascending,Ascending")
        case .neu: return ("DateCreated,Name", "Descending,Ascending")
        case .zuletztGespielt: return ("DatePlayed,Name", "Descending,Ascending")
        case .meistgespielt: return ("PlayCount,Name", "Descending,Ascending")
        }
    }

    /// A page as the server sent it, put in `SongOrder`. Jellyfin's own
    /// collation still differs at the underscore and the apostrophe
    /// (measured on the demo: "01_…" before "01 …", "I'll" before "I met"),
    /// and the merge with the other server needs every source in the one
    /// order. Within a page this is exact; a pair that straddles two pages
    /// keeps the server's order.
    nonisolated static func songPage(from songs: [JFItem], sort: MusicSortOption) -> [MusicTopSong] {
        SongOrder.sorted(songs.map(topSong(from:)), by: sort)
    }

    nonisolated static func topSong(from song: JFItem) -> MusicTopSong {
        MusicTopSong(item: songItem(from: song), albumName: song.album,
                     addedAt: SongOrder.seconds(song.dateCreated),
                     lastPlayedAt: SongOrder.seconds(song.userData?.lastPlayedDate),
                     playCount: song.userData?.playCount)
    }

    // MARK: Genres

    /// Jellyfin ships NO counts on the genre list. Counts stay nil and the
    /// shared presentation sorts alphabetically (honest limit, reported).
    func genres() async throws -> [MusicGenre] {
        guard let client else { return [] }
        return try await client.musicGenres().compactMap { item in
            guard let name = item.name, !name.isEmpty else { return nil }
            return MusicGenre(name: name)
        }
    }

    func genreAlbums(genre: String, offset: Int, size: Int) async throws -> MusicPage<LibraryItem> {
        guard let client else { return [] }
        let account = rowsAccount
        let page = try await client.albumsByGenre(genre: genre, startIndex: offset, limit: size)
        return MusicPage(items: remember(page.items.map(Self.libraryItem(fromAlbum:)), of: account), received: page.received)
    }

    func genreSongs(genre: String, offset: Int, size: Int) async throws -> MusicPage<MusicTopSong> {
        guard let client else { return [] }
        let account = rowsAccount
        let page = try await client.songsByGenre(genre: genre, startIndex: offset, limit: size)
        let result = page.items.map { MusicTopSong(item: Self.songItem(from: $0), albumName: $0.album) }
        remember(result.map(\.item), of: account)
        return MusicPage(items: result, received: page.received)
    }

    // MARK: - Playlists

    func allPlaylists() async throws -> [MusicPlaylist] {
        guard let client else { return [] }
        return try await client.playlists().map(Self.domainPlaylist)
    }

    /// Without a client nothing was made, which throws.
    func createPlaylist(name: String) async throws -> String? {
        guard let client else { throw JellyfinClient.JellyfinError.network }
        return (try await client.createPlaylist(name: name)).map { Self.itemId(playlistId: $0) }
    }

    func addSongs(_ songIds: [String], toPlaylistItemId playlistItemId: String) async throws {
        guard let client, let rawId = Self.id(playlistItemId, kind: "playlist"), !songIds.isEmpty else { return }
        let account = rowsAccount
        // Also after a failure: a long list goes in parts, and some landed.
        defer { if remembers(account) { forgetCard(of: rawId) } }
        try await client.addToPlaylist(playlistId: rawId, songIds: songIds)
    }

    /// What the card of a playlist shows of its songs, asked again once they
    /// changed: the covers and the artists.
    private func forgetCard(of rawId: String) {
        playlistMosaicCache[rawId] = nil
        playlistArtistCache[rawId] = nil
    }

    func renamePlaylist(itemId: String, newName: String) async throws {
        guard let client, let rawId = Self.id(itemId, kind: "playlist") else { return }
        try await client.renamePlaylist(playlistId: rawId, name: newName)
    }

    /// Index-based protocol → Jellyfin EntryIds: the current order resolves
    /// the indices to their PlaylistItemIds (duplicate songs stay precise.
    /// Each entry has its own id).
    func removeSongs(at indices: [Int], fromPlaylistItemId playlistItemId: String) async throws {
        guard let client, let rawId = Self.id(playlistItemId, kind: "playlist"), !indices.isEmpty else { return }
        let account = rowsAccount
        // The songs of the rows shown, against the list as the server holds
        // it now: an entry is removed only where the same song still stands.
        // Taken before the wait, after it they can be another account's.
        let shown = songsByItemId[playlistItemId]
        let songs = try await client.playlistSongs(playlistId: rawId)
        let drawn = indices.map { index in shown.flatMap { $0.indices.contains(index) ? $0[index].id : nil } }
        guard PlaylistRemoval.stillAt(indices, drawn: drawn, current: songs.map(\.id)) else {
            Logger.music.notice("PLAYLIST remove refused: the list changed under the rows shown")
            if remembers(account) { songsByItemId[playlistItemId] = nil }
            throw PlaylistRemoval.Changed()
        }
        let entryIds = indices.compactMap { songs.indices.contains($0) ? songs[$0].playlistItemId : nil }
        // Also after a failure: a long removal goes in parts, and some landed.
        defer {
            if remembers(account) {
                forgetCard(of: rawId)
                songsByItemId[playlistItemId] = nil
            }
        }
        try await client.removeFromPlaylist(playlistId: rawId, entryIds: entryIds)
    }

    func deletePlaylist(itemId: String) async throws {
        guard let client, let rawId = Self.id(itemId, kind: "playlist") else { return }
        let account = rowsAccount
        try await client.deletePlaylist(playlistId: rawId)
        guard remembers(account) else { return }
        forgetCard(of: rawId)
        itemsById[itemId] = nil
    }

    /// A playlist is asked each time, as on Subsonic: it changes here and
    /// elsewhere, and the rows its page shows (`songsByItemId`) stay what a
    /// removal is held against.
    func songIds(forItemId itemId: String) async -> [String] {
        if let songId = Self.id(itemId, kind: "song") { return [songId] }
        if let playlistId = Self.id(itemId, kind: "playlist") {
            guard let client else { MusicSongsFailure.notAsked(itemId: itemId); return [] }
            do {
                return try await client.playlistSongs(playlistId: playlistId).map(\.id)
            } catch {
                // The caller gets no songs and says so (`PlaylistPresenter.songs`).
                MusicSongsFailure.log(itemId: itemId, error)
                return []
            }
        }
        if let cached = songsByItemId[itemId] { return cached.map(\.id) }
        let account = rowsAccount
        await learnSongs(of: itemId)
        // Another account's songs are no answer to the one that asked.
        guard remembers(account) else { return [] }
        return songsByItemId[itemId]?.map(\.id) ?? []
    }

    /// Asks for the songs of an item; a failure is said in the log, and the
    /// caller finds none.
    private func learnSongs(of itemId: String) async {
        do {
            _ = try await fetchItemDetail(itemId: itemId)
        } catch {
            MusicSongsFailure.log(itemId: itemId, error)
        }
    }

    func songId(forItemId itemId: String, trackIndex: Int) async -> String? {
        let account = rowsAccount
        if songsByItemId[itemId] == nil { await learnSongs(of: itemId) }
        guard remembers(account), let songs = songsByItemId[itemId], songs.indices.contains(trackIndex) else { return nil }
        return songs[trackIndex].id
    }

    /// Per-song artist names. Same playlistSongs fetch as the
    /// mosaic, cached alongside it.
    func playlistArtistNames(forItemId itemId: String) async -> [String] {
        guard let client, let rawId = Self.id(itemId, kind: "playlist") else { return [] }
        if let cached = playlistArtistCache[rawId] { return cached }
        let account = rowsAccount
        guard let songs = await IndexRunLine.measured("playlistArtists", id: rawId, {
            try await client.playlistSongs(playlistId: rawId)
        }) else { return [] }
        let names = songs.compactMap { $0.artists?.first }
        if remembers(account) { playlistArtistCache[rawId] = names }
        return names
    }

    func playlistMosaicCoverIDs(forItemId itemId: String) async -> [String] {
        guard let client, let rawId = Self.id(itemId, kind: "playlist") else { return [] }
        if let cached = playlistMosaicCache[rawId] { return cached }
        let account = rowsAccount
        guard let songs = await IndexRunLine.measured("mosaic", id: rawId, {
            try await client.playlistSongs(playlistId: rawId)
        }) else { return [] }
        var seen = Set<String>()
        var ids: [String] = []
        for song in songs {
            guard let albumId = song.albumId, seen.insert(albumId).inserted else { continue }
            ids.append(albumId)
            if ids.count == 4 { break }
        }
        if remembers(account) { playlistMosaicCache[rawId] = ids }
        return ids
    }

    // MARK: - Shuffle / queue material

    func songItems(forItemId itemId: String) async -> [LibraryItem] {
        guard let client else { MusicSongsFailure.notAsked(itemId: itemId); return [] }
        let account = rowsAccount
        var songs: [JFItem] = []
        do {
            if let albumId = Self.id(itemId, kind: "album") {
                songs = try await client.albumSongs(albumId: albumId)
            } else if let playlistId = Self.id(itemId, kind: "playlist") {
                songs = try await client.playlistSongs(playlistId: playlistId)
            } else if let songId = Self.id(itemId, kind: "song") {
                songs = try await client.item(id: songId).map { [$0] } ?? []
            }
        } catch {
            // The caller gets no songs and says so (`ShufflePlayButton`).
            MusicSongsFailure.log(itemId: itemId, error)
        }
        return remember(songs.map(Self.songItem(from:)), of: account)
    }

    func shuffleLibrarySongItems(limit: Int) async -> [LibraryItem] {
        guard let client else { MusicSongsFailure.notAsked(itemId: providerId); return [] }
        let account = rowsAccount
        let songs: [JFItem]
        do {
            songs = try await client.randomSongs(limit: limit)
        } catch {
            MusicSongsFailure.log(itemId: providerId, error)
            return []
        }
        return remember(songs.map(Self.songItem(from:)), of: account)
    }

    // MARK: - Lyrics

    /// Nil when the server says it has none, a throw when it did not answer.
    func lyrics(songId: String) async throws -> SongLyrics? {
        guard let client else { throw JellyfinClient.JellyfinError.network }
        do {
            return Self.songLyrics(from: try await client.lyrics(songId: songId))
        } catch where JellyfinClient.saysNotThere(error) {
            // bearable, because the server itself says there are none.
            return nil
        }
    }

    // MARK: - Favorites

    func isStarred(itemId: String) async -> Bool? { await albumIsFavourite(itemId: itemId) }

    /// Sets the album's favorite state on the server; the cached set follows
    /// only what the server took (`AlbumFavourites`).
    func setStar(itemId: String, starred: Bool) async throws {
        try await setAlbumFavourite(itemId: itemId, on: starred)
    }

    // MARK: - Progress (scrobble; playlist continue = local backups only)

    /// Whether the books' stands were read by the listing of this call.
    private var booksReadNow = false

    /// A book's stand is the server's only when the books listing read in
    /// the last `fetchAllProgress`; playlists and albums carry the local
    /// fallback, which is always at hand. Before, a book without a listing
    /// had no entry and was sent over, and one listed long ago counted as
    /// the server's.
    func progressKnown(itemId: String) async -> Bool {
        booksReadNow || itemId.hasPrefix(Self.itemId(playlistId: "")) || cachedAlbumItems.contains { $0.id == itemId }
    }

    /// The playlists of the last answer: their stands lie on this device,
    /// so a list that does not read now still names whose they are.
    private var playlistsSeen: [MusicPlaylist] = []

    /// Throws when the server answered nothing of what was asked, so the
    /// caller keeps what it had and takes the stands this device kept
    /// (`ProgressUnread`); one part that failed is said in the log.
    func fetchAllProgress() async throws -> [String: BookProgress] {
        guard client != nil else { return [:] }
        let account = rowsAccount
        // The books' stands come from their listing: it is read now.
        let booksViewId = AppStorageKeys.jellyfinBooksViewIdValue
        var booksAnswered = false
        if booksViewId.isEmpty {
            booksReadNow = true
        } else {
            do {
                _ = try await fetchLibraryItems(libraryId: Self.libraryId(booksViewId: booksViewId))
                if remembers(account) { booksReadNow = true }
                booksAnswered = true
            } catch {
                if remembers(account) { booksReadNow = false }
                Logger.music.notice("JELLYFIN book stands not read, queued book stands held: \(FailureReason.of(error), privacy: .public)")
            }
        }
        let playlists: [MusicPlaylist]
        var unanswered: (any Error)?
        do {
            playlists = try await allPlaylists()
            if remembers(account) { playlistsSeen = playlists }
        } catch {
            if error.isCancellation { throw error }
            Logger.music.notice("JELLYFIN playlists not read for the progress, the last ones stand: \(FailureReason.of(error), privacy: .public)")
            if !booksAnswered { unanswered = error }
            playlists = remembers(account) ? playlistsSeen : []
        }
        var result: [String: BookProgress] = [:]
        for pl in playlists {
            let itemId = Self.itemId(playlistId: pl.id)
            result[itemId] = BookmarkProgressMath.progress(fromStand: ListeningStore.backup(itemId), duration: pl.duration)
        }
        // Books carry a real server position (UserData per file), read by the
        // last listing. They are the one Jellyfin kind whose progress travels
        // between devices without the local fallback.
        result.merge(bookProgressByItemId) { _, book in book }
        // Albums join the local fallback: Jellyfin has no per-song bookmark API.
        for album in cachedAlbumItems {
            result[album.id] = BookmarkProgressMath.progress(fromStand: ListeningStore.backup(album.id),
                                                             duration: album.media?.duration)
        }
        if let unanswered { throw ProgressUnread(own: result, cause: unanswered) }
        return result
    }

    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
        guard let client else {
            // Switched off, nothing is owed; a sign-in that cannot be read
            // yet owes the place its server keeps.
            if accessUnknown, serverPlace(itemId: itemId).isAsked { throw JellyfinClient.JellyfinError.network }
            return
        }
        do {
            try await write(itemId: itemId, currentTime: currentTime, duration: duration, isFinished: isFinished, with: client)
        } catch {
            throw MusicAccountSwitch.failure(error, writing: (client.serverURL, client.username),
                                             stored: (AppStorageKeys.jellyfinServerURLValue, AppStorageKeys.jellyfinUsernameValue))
        }
    }

    /// The whole write goes through the one client it began with: another
    /// account may take the place while it waits.
    private func write(itemId: String, currentTime: Double, duration: Double, isFinished: Bool,
                       with client: JellyfinClient) async throws {
        // A BOOK keeps a real position, and it travels the measured
        // road. The session route (`/Sessions/Playing…`) was measured NOT to
        // persist anything (it read back as 0), so it is not used here even
        // though it is the more obvious one.
        if let bookId = Self.id(itemId, kind: "book") {
            // The switch is the id's form, given at listing time from the
            // element's type, never a cache hit: a folded book whose tracks
            // are not in memory (a restart, a queued offline write) fetches
            // its detail first, so no write ever lands on a folder element.
            if JellyfinBookFold.parseFoldedRawId(bookId) != nil {
                // The files as the detail names them, not as they are kept
                // after the wait: those can be another account's.
                let account = rowsAccount
                var known = foldedTracksByItemId[itemId]
                if known == nil { known = try await fetchItemDetail(itemId: itemId).media.tracks }
                guard let tracks = known else {
                    Logger.music.error("JELLYFIN folded write skipped: no tracks after detail item=\(itemId, privacy: .private(mask: .hash))")
                    return
                }
                try await writeFoldedPosition(itemId: itemId, tracks: tracks, currentTime: currentTime,
                                              duration: duration, isFinished: isFinished, of: account, with: client)
                return
            }
            try await client.setPlaybackPosition(itemId: bookId, seconds: currentTime,
                                                 isFinished: isFinished)
            return
        }
        // Music keeps no position. A song is not resumed, it is played again.
        // The moment of hearing is this call, not the answer of the server.
        let heard = Date()
        if scrobbles.songs(of: itemId, learned: songsByItemId[itemId]) == nil {
            // Nobody asked for the songs of this title in this run of the
            // app, and it is no download that names them itself. Without
            // them there is no play to count; the next call asks again.
            let account = rowsAccount
            do {
                let songs = try await Self.songsNow(of: itemId, with: client)
                guard remembers(account) else { return }
                songsByItemId[itemId] = songs
            } catch {
                Logger.music.error("JELLYFIN play not counted, the songs of the title did not come item=\(itemId, privacy: .private(mask: .hash)) reason=\(FailureReason.of(error), privacy: .public)")
                return
            }
        }
        guard let songs = scrobbles.songs(of: itemId, learned: songsByItemId[itemId]),
              let song = ScrobbleTurn.song(at: currentTime, in: songs) else { return }
        let next = songs.first { $0.start > song.start }?.start ?? duration
        // A play is counted once per song change, by the one rule. One that
        // did not go through waits (`HeldPlays`); one the server refused for
        // its song is logged and asked again at the next call.
        if let refused = await scrobbles.count(song, offset: max(0, currentTime - song.start),
                                               length: max(0, next - song.start), in: itemId,
                                               send: { song in
            try await self.plays.count(song, for: Self.account(of: client), heard: heard) { try await client.markPlayed(itemId: $0, at: heard) }
        }) {
            Logger.music.error("JELLYFIN play count failed song=\(refused.song, privacy: .private(mask: .hash)) reason=\(FailureReason.of(refused.error), privacy: .public)")
        }
    }

    private static func account(of client: JellyfinClient) -> String {
        HeldPlayRule.account(service: heldPlays, server: client.serverURL, user: client.username)
    }
    private static let heldPlays = "jf"

    /// The server is asked before every play: it takes the moment as it
    /// comes, and an older one would set the date of the last play back. A
    /// 404 is its word on the song only when it answers for the user too.
    func sendHeldPlays() async {
        guard let client else { return }
        await plays.send(for: Self.account(of: client), slackMs: 1_000, last: { song in
            guard let data = try await client.item(id: song)?.userData else { return .unnamed }
            guard let date = data.lastPlayedDate else { return .never }
            return ServerTimestamp.milliseconds(date).map { .at(ms: $0) } ?? .unnamed
        }, lacks: { failure in
            guard case .http(404)? = failure as? JellyfinClient.JellyfinError else { return false }
            return await client.answersForTheUser()
        }, { song, ms in try await client.markPlayed(itemId: song, at: Date(timeIntervalSince1970: ms / 1000)) })
    }

    /// The songs of a title with their starts, as its detail lays them out.
    private static func songsNow(of itemId: String, with client: JellyfinClient) async throws -> [ScrobbleTurn.Song] {
        if let songId = id(itemId, kind: "song") { return [(songId, 0)] }
        let songs: [JFItem]
        if let albumId = id(itemId, kind: "album") {
            songs = try await client.albumSongs(albumId: albumId)
        } else if let playlistId = id(itemId, kind: "playlist") {
            songs = try await client.playlistSongs(playlistId: playlistId)
        } else {
            throw JellyfinClient.JellyfinError.decoding
        }
        return tracksAndChapters(from: songs).0.map { ($0.contentUrl, $0.startOffset ?? 0) }
    }

    // MARK: - Bookmarks (unsupported. No capability)

    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}

    // MARK: - Wire → domain mapping (pure, tested)

    nonisolated static func seconds(fromTicks ticks: Double?) -> Double? {
        ticks.map { $0 / 10_000_000 }
    }

    /// When the server's position was written: the newest `LastPlayedDate`
    /// of the item or its elements, in epoch ms; nil when none carries one
    /// (a position written before the app sent the date).
    nonisolated static func standMs(_ userData: [JFUserData?]) -> Double? {
        userData.compactMap { epochMs(fromJFDate: $0?.lastPlayedDate) }.max()
    }

    /// Jellyfin `DateCreated` → epoch ms. The 7-digit fraction Jellyfin sends
    /// is trimmed to 3 digits (ISO8601DateFormatter's supported shape).
    nonisolated static func epochMs(fromJFDate raw: String?) -> Double? {
        guard let raw, !raw.isEmpty else { return nil }
        var normalized = raw
        if let dot = raw.firstIndex(of: ".") {
            let fraction = raw[raw.index(after: dot)...].prefix(while: \.isNumber)
            let suffix = raw[raw.index(dot, offsetBy: fraction.count + 1)...]
            normalized = String(raw[..<dot]) + "." + fraction.prefix(3) + String(suffix)
        }
        return PlaylistPresentation.changedDate(normalized).map { $0.timeIntervalSince1970 * 1000 }
    }

    /// A Jellyfin audiobook as a library item.
    ///
    /// ONE track, no chapters, and that is not a gap: measured, a book on
    /// Jellyfin is exactly one file, `Chapters` is 0, and Jellyfin generates
    /// none for `AudioBook`. Building a chapter assembly here would be building
    /// for a case the server does not produce.
    nonisolated static func libraryItem(fromBook book: JFItem) -> LibraryItem {
        LibraryItem(
            id: itemId(bookId: book.id),
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: book.name, authorName: book.albumArtist ?? book.artists?.first,
                    narratorName: nil, seriesName: nil,
                    genres: book.genres?.isEmpty == false ? book.genres : nil,
                    publishedYear: book.productionYear.map { LenientString(String($0)) },
                    description: book.overview
                ),
                duration: seconds(fromTicks: book.runTimeTicks),
                chapters: nil, tracks: nil
            ),
            addedAt: epochMs(fromJFDate: book.dateCreated)
        )
    }

    /// A folded book as a library item: the files of one folder as one book,
    /// keyed by the folder. The cover is the folder's, which Jellyfin fills
    /// from its files.
    nonisolated static func libraryItem(fromFolded group: JellyfinBookFold.Group,
                                        folderName: String?) -> LibraryItem {
        let first = group.elements[0]
        let total = group.elements.reduce(0.0) { $0 + (seconds(fromTicks: $1.runTimeTicks) ?? 0) }
        return LibraryItem(
            id: itemId(bookId: group.rawId),
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: JellyfinBookFold.title(of: group.elements, folderName: folderName),
                    authorName: JellyfinBookFold.author(of: group.elements),
                    narratorName: nil, seriesName: nil,
                    genres: first.genres?.isEmpty == false ? first.genres : nil,
                    publishedYear: first.productionYear.map { LenientString(String($0)) },
                    description: first.overview),
                duration: total, chapters: nil, tracks: nil),
            addedAt: epochMs(fromJFDate: first.dateCreated))
    }

    nonisolated static func itemId(bookId: String) -> String { "jf:book:\(bookId)" }

    /// Which of the user's libraries is the audiobook one. Measured key:
    /// `CollectionType: "books"`.
    nonisolated static func booksView(in views: [JFItem]) -> JFItem? {
        views.first { $0.collectionType?.lowercased() == "books" }
    }

    nonisolated static func libraryItem(fromAlbum album: JFItem) -> LibraryItem {
        LibraryItem(
            id: itemId(albumId: album.id),
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: album.name, authorName: album.albumArtist ?? album.artists?.first,
                    narratorName: nil, seriesName: nil,
                    genres: album.genres?.isEmpty == false ? album.genres : nil,
                    publishedYear: album.productionYear.map { LenientString(String($0)) },
                    description: nil
                ),
                duration: seconds(fromTicks: album.runTimeTicks),
                chapters: nil, tracks: nil
            ),
            addedAt: epochMs(fromJFDate: album.dateCreated),
            // The shelf's own last listen, also from another client.
            lastPlayedAt: epochMs(fromJFDate: album.userData?.lastPlayedDate)
        )
    }

    nonisolated static func songItem(from song: JFItem) -> LibraryItem {
        LibraryItem(
            id: itemId(songId: song.id),
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: song.name, authorName: song.artists?.first ?? song.albumArtist,
                    narratorName: nil, seriesName: nil, genres: nil,
                    publishedYear: nil, description: nil),
                duration: seconds(fromTicks: song.runTimeTicks), chapters: nil, tracks: nil),
            addedAt: nil)
    }

    nonisolated static func domainArtist(_ item: JFItem) -> MusicArtist {
        MusicArtist(id: item.id, itemId: itemId(artistId: item.id), name: item.name, albumCount: item.childCount)
    }

    nonisolated static func domainPlaylist(_ item: JFItem) -> MusicPlaylist {
        MusicPlaylist(
            id: item.id, itemId: itemId(playlistId: item.id), name: item.name, songCount: item.childCount,
            duration: seconds(fromTicks: item.runTimeTicks),
            changedAt: epochMs(fromJFDate: item.dateCreated))
    }

    nonisolated static func songLyrics(from response: JFLyricsResponse) -> SongLyrics? {
        guard let rawLines = response.lyrics, !rawLines.isEmpty else { return nil }
        let synced = response.metadata?.isSynced == true
        let lines = rawLines.compactMap { line -> LyricsLine? in
            guard let text = line.text else { return nil }
            return LyricsLine(start: synced ? seconds(fromTicks: line.start) : nil, text: text)
        }
        guard !lines.isEmpty else { return nil }
        return SongLyrics(synced: synced, lines: lines)
    }

    nonisolated private static func tracksAndChapters(from songs: [JFItem])
        -> (tracks: [ABSAudioTrack], chapters: [ABSChapter], total: Double) {
        MusicTrackAssembly.build(songs.map {
            MusicTrackAssembly.Song(id: $0.id, title: $0.name,
                                    duration: seconds(fromTicks: $0.runTimeTicks) ?? 0, size: nil,
                                    artist: $0.artists?.first ?? $0.albumArtist, coverArt: $0.albumId)
        })
    }

    // MARK: - Id namespace

    /// The books library carries its Jellyfin view id, so the browse
    /// call knows which parent to ask.
    nonisolated static func libraryId(booksViewId: String) -> String { "jf:books:\(booksViewId)" }
    nonisolated static func booksViewId(fromLibraryId libraryId: String) -> String? {
        id(libraryId, kind: "books")
    }

    nonisolated static func itemId(albumId: String) -> String { "jf:album:\(albumId)" }
    nonisolated static func itemId(playlistId: String) -> String { "jf:playlist:\(playlistId)" }
    nonisolated static func itemId(songId: String) -> String { "jf:song:\(songId)" }
    nonisolated static func itemId(artistId: String) -> String { "jf:artist:\(artistId)" }

    nonisolated static func owns(itemId: String) -> Bool { itemId.hasPrefix("jf:") }

    nonisolated static func id(_ itemId: String, kind: String) -> String? {
        ItemNamespace.jellyfinId(itemId, kind: kind)
    }

    nonisolated private static func rawId(_ itemId: String) -> String? {
        guard itemId.hasPrefix("jf:") else { return nil }
        let raw = itemId.split(separator: ":", omittingEmptySubsequences: false).dropFirst(2).joined(separator: ":")
        return raw.isEmpty ? nil : raw
    }

    nonisolated func owns(itemId: String) -> Bool { Self.owns(itemId: itemId) }
    nonisolated func kind(of itemId: String) -> MusicItemKind? {
        if Self.id(itemId, kind: "album") != nil { return .album }
        if Self.id(itemId, kind: "playlist") != nil { return .playlist }
        if Self.id(itemId, kind: "song") != nil { return .song }
        if Self.id(itemId, kind: "artist") != nil { return .artist }
        return nil
    }
    nonisolated func itemId(playlistId: String) -> String { Self.itemId(playlistId: playlistId) }
    nonisolated func itemId(songId: String) -> String { Self.itemId(songId: songId) }
    nonisolated func itemId(artistId: String) -> String { Self.itemId(artistId: artistId) }
    nonisolated func artistId(fromItemId itemId: String) -> String? { Self.id(itemId, kind: "artist") }
}

// MARK: - Global search

extension JellyfinProvider: SearchableProvider {
    @MainActor
    func search(query: String) async throws -> [SearchResult] {
        let account = rowsAccount
        guard let client, await Reachability.isConnected() else { return offlineSearch(query) }
        let hits = try await client.search(term: query)
        var out: [SearchResult] = []
        for hit in hits {
            guard let name = hit.name else { continue }
            switch hit.type {
            case "MusicArtist":
                if remembers(account) { searchedArtistsById[hit.id] = Self.domainArtist(hit) }
                out.append(SearchResult(
                    id: itemId(artistId: hit.id), kind: .artist, title: name,
                    coverURL: coverURL(forItemId: itemId(artistId: hit.id))))
            case "MusicAlbum":
                let item = Self.libraryItem(fromAlbum: hit)
                remember([item], of: account)
                out.append(SearchResult(
                    id: item.id, kind: .album, title: item.title,
                    subtitle: hit.albumArtist, coverURL: coverURL(forItemId: item.id)))
            case "Audio":
                let item = Self.songItem(from: hit)
                if itemsById[item.id] == nil { remember([item], of: account) }
                out.append(SearchResult(
                    id: item.id, kind: .song, title: name,
                    subtitle: hit.artists?.first, coverURL: coverURL(forItemId: item.id)))
            case "Playlist":
                // Jellyfin ships playlist hits SERVER-side (unlike
                // Subsonic's local filter. Honest asymmetry, reported).
                let pid = itemId(playlistId: hit.id)
                if remembers(account), itemsById[pid] == nil {
                    itemsById[pid] = LibraryItem(
                        id: pid,
                        media: LibraryItemMedia(
                            metadata: LibraryItemMetadata(
                                title: name, authorName: nil, narratorName: nil,
                                seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                            duration: nil, chapters: nil, tracks: nil),
                        addedAt: nil)
                }
                out.append(SearchResult(
                    id: pid, kind: .playlist, title: name,
                    coverURL: coverURL(forItemId: pid)))
            default:
                continue
            }
        }
        return out
    }

    private func offlineSearch(_ query: String) -> [SearchResult] {
        itemsById.values.compactMap { item in
            guard PodcastLocalSearch.matches(item.title, query)
                || (item.author.map { PodcastLocalSearch.matches($0, query) } ?? false)
            else { return nil }
            guard let kind = SearchResult.offlineKind(of: item.id) else { return nil }
            return SearchResult(
                id: item.id, kind: kind, title: item.title,
                subtitle: item.author, coverURL: coverURL(forItemId: item.id),
                isPlayableNow: DownloadManager.shared.isDownloaded(itemId: item.id))
        }
    }
}

extension JellyfinProvider: AlbumFavourites {
    var albumFavouriteSet: Set<String>? {
        get { favoriteAlbumIds }
        set { favoriteAlbumIds = newValue }
    }
    var albumFavouriteLogName: String { "JELLYFIN favorite" }
    func albumFavouriteId(of itemId: String) -> String? { Self.id(itemId, kind: "album") }
    func fetchAlbumFavourites() async throws -> Set<String>? {
        guard let client else { return nil }
        let account = rowsAccount
        let read = Set(try await client.favoriteAlbums().map(\.id))
        return remembers(account) ? read : nil
    }
    func sendAlbumFavourite(albumId: String, on: Bool) async throws {
        guard let client else { throw albumFavouriteUnavailable }
        try await client.setFavorite(itemId: albumId, on: on)
    }
    var albumFavouriteUnavailable: Error { JellyfinClient.JellyfinError.network }
}
