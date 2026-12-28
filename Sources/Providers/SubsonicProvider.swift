// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// AudioProvider for Subsonic-compatible music servers (Navidrome & co.). A new
/// media TYPE for Mär: music, not spoken audio. Mapping to the shared domain:
/// an ALBUM becomes one multi-track `LibraryItem`. Its songs are `tracks` and
/// each song also gets a `chapter`, so the existing player treats "next chapter"
/// as "next song" without any change. Auth rides in the stream/cover URLs
/// (query params), so `streamAuthHeaders` stays empty; a redirect of a song
/// is asked for ahead, so they reach no other host (`SignInReach.rides`).
@MainActor
final class SubsonicProvider: AudioProvider, MusicProvider {
    static let shared = SubsonicProvider()
    private init() { reloadConfig() }
    #if DEBUG
    /// For witnesses: a provider of their own over a client of their own,
    /// with folders and a read of the kept song list of their own where a
    /// case hands them in.
    init(client: SubsonicClient, folders: ((MediaType) -> [String])? = nil, plays: HeldPlays = HeldPlays(database: nil),
         songList: ((String) async -> SongCatalog?)? = nil) {
        self.client = client
        self.plays = plays
        state = SubsonicAccountState(account: Self.account(of: client))
        givenFolders = folders
        givenSongList = songList
    }
    /// For witnesses: the lists the pages show, gone as after a reload of
    /// the settings.
    func _testForgetShownSongs() { state.lists = SubsonicAccountState.Lists() }
    #endif

    private var client: SubsonicClient?
    /// The plays that wait for the server.
    private var plays = HeldPlays.app
    /// The folders of each type in place of the ones the person chose.
    private var givenFolders: ((MediaType) -> [String])?
    /// The read of the kept song list in place of the documents store.
    private var givenSongList: ((String) async -> SongCatalog?)?

    /// What this run learned at the account signed in now. Whoever asks the
    /// server takes the state before the first wait and writes the answer
    /// there, so a late answer stands with the account it was asked for.
    private var state = SubsonicAccountState(account: nil)
    /// When a server refused its bookmarks; a case moves it on.
    var bookmarkClock: () -> ContinuousClock.Instant = { ContinuousClock.now }
    var itemsById: [String: LibraryItem] {
        get { state.itemsById }
        set { state.itemsById = newValue }
    }

    func trackPlayCounts(forItemId itemId: String) -> [Int?] {
        state.lists.playCounts[itemId] ?? []
    }

    var providerId: String { "sub" }
    /// Named by the type the server reports ("Navidrome"), else "Subsonic".
    var sourceNames: [String: String] {
        [providerId: MusicSourceName.name(providerId: providerId, reportedType: client?.reportedType)]
    }
    /// What this server is used for, as the user set it. One account can be
    /// both a music library and a Booksonic audiobook shelf at once. The
    /// audiobook side runs through the generic AudioProvider rail (albums are
    /// books, tracks are chapters); the music UI is untouched.
    ///
    /// A type only appears here once it can actually be delivered: with
    /// two modes that means an assigned music folder, so a half-finished setup
    /// shows a gap on the source page instead of an empty tab.
    var mediaTypes: Set<MediaType> {
        Set(MediaType.allCases.filter { AppStorageKeys.subsonicActive(for: $0) })
    }
    /// The same gap as the Jellyfin source, from the other side: here the
    /// person assigns folders to types, so moving books from one folder to
    /// another changes WHICH library serves them while `mediaTypes` stays
    /// exactly as it was. Sorted, because a dictionary has no order and an
    /// unordered value would move without anything having changed.
    func servingSignature(for type: MediaType) -> String {
        AppStorageKeys.subsonicAssignment.byLibrary
            .filter { $0.value == type }
            .keys.sorted().joined(separator: "+")
    }
    /// Password login + own search; content is streamed from a server and can be
    /// downloaded for offline. Marks stay with the server: "played" is a
    /// scrobble per track, the position of a playlist or album a bookmark.
    var keepsMarksOnDevice: Bool { false }
    /// The place of an album or a playlist is a bookmark, and not every
    /// server has them: unknown until they were read once. One that says it
    /// has none answers every question with that, so nothing waits for good
    /// (`refused`).
    /// Switched off, nothing is asked and nothing is owed.
    func serverPlace(itemId: String) -> ServerPlace {
        guard Self.continueScope(itemId: itemId) else { return .notKept }
        if accessUnknown { return .unknown }
        guard let client else { return .notKept }
        if state.bookmarks.wereRead { return .kept }
        return state.bookmarks.isRefused(gaveThem: BookmarkAnswer.gave(Self.account(of: client))) ? .refused : .unknown
    }
    var capabilities: ProviderCapabilities { [.passwordLogin, .remoteSearch, .downloadable] }
    var streamAuthHeaders: [String: String] { [:] }

    /// Only surfaces the Music tab when configured AND effectively active
    /// (music tab ∧ subsonic on). `client != nil` already implies active.
    var isAvailable: Bool {
        AppStorageKeys.subsonicActive && client != nil
    }

    /// The stored password could not be read (`holdsSignIn`): no client, not
    /// available, and not known to be signed out either.
    private(set) var accessUnknown: Bool = false

    /// Every return of the scene: while the password could not be read,
    /// read it again; once it reads, the client is built as after a change.
    func rereadIfUnknown() {
        guard accessUnknown else { return }
        reloadConfig()
    }

    /// Before a new address is stored: on a switch (`ServerAddressSwitch`)
    /// the stored server leaves the device (`ServerLeaving`: its player, its
    /// rows), as with Jellyfin; its password goes in `passwordAfterAddress`.
    /// Answers whether anything was forgotten.
    @discardableResult
    static func forgetAccessOnSwitch(to newURL: String, user newUser: String? = nil,
                                     player: PlayerCoordinator? = nil) -> Bool {
        // Another user at the same address is another account
        // (`ServerAddressSwitch.isAccountSwitch`); nil keeps the stored user.
        let storedUser = AppStorageKeys.subsonicUsernameValue
        guard ServerAddressSwitch.isAccountSwitch(fromAddress: AppStorageKeys.subsonicServerURLValue, fromUser: storedUser,
                                                  toAddress: newURL, toUser: newUser ?? storedUser) else { return false }
        if NamedMove.begins(.subsonic, to: newURL, user: newUser ?? storedUser) { return false }
        // Another user at the same address: the stands the user before
        // queued there stay theirs and are not written into the new account.
        let former = AppStorageKeys.subsonicServerURLValue
        let userOnly = !ServerAddressSwitch.isSwitch(from: former, to: newURL)
        MusicAccountSwitch.generation += 1
        HeldPlays.app.forget(service: heldPlays)
        ServerLeaving.endPlayer(ItemNamespace.isSubsonic, replaced: true, player: player)
        // The places kept on the device wait for whoever leaves.
        let leaving = AccountStamp.now(.subsonic)
        if let leaving {
            let places = HeldStands(defaults: AppStorageKeys.store)
            places.takeLastTitles(from: leaving, playing: nil, owns: ItemNamespace.isSubsonic)
            places.take(from: leaving, playing: nil, owns: ItemNamespace.isSubsonic)
        }
        ServerLeaving.forgetConsent(former, for: newURL)
        // The libraries and what each feeds belong to the account: their ids
        // name nothing, or another folder, on the next one.
        AppStorageKeys.subsonicKnownLibraries = []
        AppStorageKeys.subsonicAssignment = SourceLibraryAssignment()
        // Held at once, before the new account's access is stored: no
        // stand of the user before goes out with it, also after an end of
        // the app before the forget.
        let queue = SyncQueue.shared
        if userOnly { queue.holdForSwitch(server: former, toUser: newUser ?? storedUser) }
        Task {
            await ServerLeaving.forget(ItemNamespace.isSubsonic, covers: .subsonic, replaced: true, player: player)
            if userOnly {
                await queue.forgetPending(onServer: former, leaving: leaving)
                queue.release(server: former)
            }
            await DownloadManager.shared.forgetPlaces(of: ItemNamespace.isSubsonic)
        }
        Logger.music.notice("SUBSONIC account switch: the titles of the stored account are forgotten")
        return true
    }

    /// What was written under the address the server moved from is of now.
    static func followNamedMove() {
        NamedMove.follow(.subsonic, address: AppStorageKeys.subsonicServerURLValue, user: AppStorageKeys.subsonicUsernameValue, plays: heldPlays)
    }

    /// Before a new address is stored: the same server no longer encrypted
    /// forgets the key sign-in chosen and offered there. The key of a
    /// server carries no scheme, so the values would stand again the day
    /// the address goes back to https, without the person's switch. The
    /// stored address is read the way the drop reads it, so one stored
    /// without a scheme names the server its values were written under.
    @discardableResult
    static func forgetKeyChoiceOnDrop(to newURL: String) -> Bool {
        let stored = AppStorageKeys.subsonicServerURLValue
        guard ServerAddressSwitch.dropsEncryption(from: stored, to: newURL),
              let server = ServerAddressSwitch.address(of: stored).map(SubsonicClient.serverKey(for:)) else { return false }
        SubsonicClient.forgetKeyChoice(server: server)
        Logger.music.notice("SUBSONIC address drops encryption: the key sign-in chosen there is forgotten")
        return true
    }

    /// Before a new address is stored: on a switch (`ServerAddressSwitch`)
    /// the stored password, or the key the stored server handed out, goes
    /// with that server and is forgotten. The form fills the field with it,
    /// so the field's text is kept only when the person typed another one
    /// for the new server.
    static func passwordAfterAddress(_ newURL: String, user newUser: String? = nil, typed: String, isTyped: Bool = false) -> String {
        let storedUser = AppStorageKeys.subsonicUsernameValue
        let after = ServerAddressSwitch.password(typed: typed, stored: AppStorageKeys.subsonicStoredPassword,
                                                 from: AppStorageKeys.subsonicServerURLValue, to: newURL,
                                                 fromUser: storedUser, toUser: newUser ?? storedUser, isTyped: isTyped)
        if after.forgetsStored {
            AppStorageKeys.setSubsonicPassword("")
            Logger.music.notice("SUBSONIC address switch: the password of the stored server is forgotten")
        }
        return after.field
    }

    /// The person's own API key goes the way of the password: on a switch
    /// of server or user it is forgotten with the stored server, by the
    /// same rule.
    static func apiKeyAfterAddress(_ newURL: String, user newUser: String? = nil, typed: String, isTyped: Bool = false) -> String {
        let storedUser = AppStorageKeys.subsonicUsernameValue
        let after = ServerAddressSwitch.password(typed: typed, stored: AppStorageKeys.subsonicStoredApiKey,
                                                 from: AppStorageKeys.subsonicServerURLValue, to: newURL,
                                                 fromUser: storedUser, toUser: newUser ?? storedUser, isTyped: isTyped)
        if after.forgetsStored {
            AppStorageKeys.setSubsonicApiKey("")
            Logger.music.notice("SUBSONIC address switch: the API key of the stored server is forgotten")
        }
        return after.field
    }

    /// The client the stored settings describe; nil without an address or
    /// a user.
    static func storedClient() -> SubsonicClient? {
        SubsonicClient(serverURL: AppStorageKeys.subsonicServerURLValue,
                       username: AppStorageKeys.subsonicUsernameValue,
                       password: AppStorageKeys.subsonicStoredPassword,
                       apiKey: AppStorageKeys.subsonicStoredApiKey)
    }

    /// Whether the stored sign-in cannot be read yet (the device not
    /// unlocked since it started): then no client is built and no request
    /// asks with an empty password or without the person's API key. One
    /// never stored is no such case.
    static func holdsSignIn(read: (String) -> KeychainRead = { KeychainStore.read(forKey: $0) }) -> Bool {
        read(KeychainKey.subsonicPassword) == .unreadable || read(KeychainKey.subsonicApiKey) == .unreadable
    }

    /// Rebuild the client from the stored settings (call after a settings change).
    func reloadConfig() {
        Self.followNamedMove()
        let withoutPassword = AppStorageKeys.subsonicStoredPassword?.isEmpty ?? true
        // Build the client ONLY when the source is effectively active (music
        // tab ∧ subsonic on). Otherwise nil, so the `guard let client` in
        // every method is THE one gate and ALL calls (including cross-tab
        // callers like Home's albumShelf) stop.
        // Unknown never becomes empty: a password that cannot be read yet
        // holds the client instead of asking with an empty one.
        accessUnknown = AppStorageKeys.subsonicActive && Self.holdsSignIn()
        if accessUnknown {
            client = nil
            Logger.music.notice("SUBSONIC sign-in unreadable until the device is unlocked: no client, nothing asked")
        } else if AppStorageKeys.subsonicActive {
            client = Self.storedClient()
        } else {
            client = nil
        }
        // The song covers belong to the server they were learned from, and
        // so do the songs it did not answer for.
        songCoverStore = nil
        songCoversUnanswered = UnansweredSongs(server: "")
        // What was learned at another account stays with it; the lists of the
        // pages are read anew after every reload.
        takeAccount(server: AppStorageKeys.subsonicServerURLValue, user: AppStorageKeys.subsonicUsernameValue)
        state.lists = SubsonicAccountState.Lists()
        // And the song list of another server or user.
        if let client, let songCatalogName, songCatalogName != Self.songCatalogName(for: client) {
            self.songCatalogName = nil
            songCatalogKept = nil
            songCatalogCheckedAt = nil
            sortedSongs = [:]
        }
        // Availability may have flipped (toggle, credentials). The tab
        // bar reacts live in both directions.
        Logger.music.notice("subsonic config reloaded (active=\(AppStorageKeys.subsonicActive), client=\(self.client != nil))")
        AppSession.shared.notifySourcesChanged()
        // This is the spot that effectively deactivates the
        // source. Never let it happen silently.
        if AppStorageKeys.subsonicActive, client == nil, !accessUnknown {
            Logger.music.error("subsonic source enabled but client rebuild failed (URL/user missing)")
        } else if AppStorageKeys.subsonicActive, withoutPassword, !accessUnknown {
            Logger.music.error("subsonic client built WITHOUT a password (none stored)")
        }
    }

    /// What plays keeps its songs and its counts through a reload of the
    /// settings; another account begins with a state of its own.
    func takeAccount(server: String, user: String) {
        let account = ScrobbleBook.account(server: server, user: user)
        guard state.account != account else { return }
        let goesOn = state.account.map { AddressMoves(defaults: AppStorageKeys.store).isGoneOn(from: $0, to: account) } ?? true
        if goesOn { state.account = account } else { state = SubsonicAccountState(account: account) }
    }

    private static func account(of client: SubsonicClient) -> String {
        ScrobbleBook.account(server: client.baseURL.absoluteString, user: client.username)
    }

    func notePlaybackStarted(itemId: String) {
        state.scrobbles.starts(itemId, songs: state.lists.songs[itemId])
    }

    /// ScenePhase revalidation. Reconnect silently when the source
    /// should be active (user toggle on) but the client is currently missing.
    func reconnectIfNeeded() {
        if !isAvailable, AppStorageKeys.subsonicEnabledValue { reloadConfig() }
    }

    /// Validate server + credentials; returns a user-facing error string or nil.
    func testConnection() async -> String? {
        reloadConfig()
        // Same rule as the Jellyfin page and as this page's own button: the
        // cause that really holds, never a list of three.
        if let missing = SourceReadiness.missing(active: AppStorageKeys.subsonicActive,
                                            sourceEnabled: AppStorageKeys.subsonicEnabledValue,
                                                 servesAnything: !AppStorageKeys.subsonicModes.isEmpty,
                                                 address: AppStorageKeys.subsonicServerURLValue,
                                                 username: AppStorageKeys.subsonicUsernameValue) {
            return missing.sentence
        }
        guard let client else { return SourceReadiness.address.sentence }
        do { try await client.ping(); return nil }
        catch { return ErrorSentence.of(error) }
    }

    /// Fires after a SUCCESSFUL library sync. The live Music tab
    /// re-runs its existing load path on this signal (the sync itself only
    /// fills the provider cache, which a mounted view model never re-reads).
    let librarySynced = PassthroughSubject<Void, Never>()

    /// Seam: injectable history store so the sync core is testable.
    var historyStore: any SyncHistoryStoring = SyncHistoryStore.shared

    /// The music library refresh as a VISIBLE operation (sync parity
    /// with the other sources): fetch the album list fresh, remember it, and
    /// record a history entry. Numbers, duration, errors in clear text.
    func syncLibraryNow() async -> String? {
        guard let client else {
            // A press that never reaches the sync core must be
            // visible in the device log.
            Logger.music.error("music sync pressed but no client (URL/user missing)")
            return (SourceReadiness.missing(active: AppStorageKeys.subsonicActive,
                                            sourceEnabled: AppStorageKeys.subsonicEnabledValue,
                                            servesAnything: !AppStorageKeys.subsonicModes.isEmpty,
                                            address: AppStorageKeys.subsonicServerURLValue,
                                            username: AppStorageKeys.subsonicUsernameValue)
                    ?? .address).sentence
        }
        let scope = folderScope(for: .music)
        return await runLibrarySync {
            try await client.wholeAlbumList(musicFolderIds: scope)
        }
    }

    /// Testable core (fetch injected): success remembers the albums, records
    /// a `.music` history entry and fires `librarySynced`; failure records an
    /// error entry. Every path logs, so a device report can be read.
    func runLibrarySync(fetch: () async throws -> [SubsonicAlbum]) async -> String? {
        let started = Date(), state = self.state
        Logger.music.notice("music sync started")
        do {
            let albums = try await fetch()
            remember(await Self.mapAlbums(albums), in: state)
            let songs = albums.reduce(0) { $0 + ($1.songCount ?? 0) }
            historyStore.append(SyncHistory.entry(
                service: .music, direction: .down,
                counters: [.init(key: .albumsUpdated, value: albums.count),
                           .init(key: .songsUpdated, value: songs)],
                duration: Date().timeIntervalSince(started),
                deviceId: SyncHistoryStore.entryDeviceId, startedAt: started))
            Logger.music.notice("music sync ok: \(albums.count) albums, \(songs) songs — history entry appended")
            librarySynced.send()
            return nil
        } catch {
            let message = ErrorSentence.of(error)
            historyStore.append(SyncHistory.entry(
                service: .music, direction: .down, counters: [],
                duration: Date().timeIntervalSince(started),
                error: message,
                deviceId: SyncHistoryStore.entryDeviceId, startedAt: started))
            Logger.music.error("music sync failed: \(message, privacy: .public) — error entry appended")
            return message
        }
    }

    // MARK: - Library

    func fetchLibraries() async throws -> [ABSLibrary] {
        [ABSLibrary(id: "sub", name: String(localized: "Music"), mediaType: "music")]
    }

    /// The server's own top-level folders, and the ONE place that refreshes the
    /// cached list the activation gate reads. Assignments for folders that
    /// vanished are dropped in the same breath. Otherwise a mode keeps looking
    /// complete because of a folder that no longer exists.
    @discardableResult
    func refreshLibraries() async throws -> [SourceLibrary] {
        guard let client else { return AppStorageKeys.subsonicKnownLibraries }
        let account = MusicAccountSwitch.generation
        let folders = try await client.musicFolders()
        // An answer of the account before does not land in this one.
        guard MusicAccountSwitch.generation == account else { throw CancellationError() }
        AppStorageKeys.subsonicKnownLibraries = folders
        AppStorageKeys.subsonicAssignment = AppStorageKeys.subsonicAssignment.pruned(toKnown: folders)
        Logger.music.notice("subsonic music folders: \(folders.count)")
        AppSession.shared.notifySourcesChanged()
        return folders
    }

    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] {
        try await albums(musicFolderIds: [libraryId == providerId ? nil : libraryId].compactMap { $0 })
    }

    /// The type-scoped fetch. With one mode the folder list is not consulted at
    /// all, so the call is byte-for-byte the one this source always made.
    func fetchLibraryItems(for type: MediaType) async throws -> [LibraryItem] {
        guard AppStorageKeys.subsonicActive(for: type) else { return [] }
        let modes = AppStorageKeys.subsonicModes
        guard modes.count > 1 else { return try await albums(musicFolderIds: []) }
        return try await albums(musicFolderIds: SourceLibraries.libraries(
            for: type, modes: modes,
            known: AppStorageKeys.subsonicKnownLibraries,
            assignment: AppStorageKeys.subsonicAssignment))
    }

    /// The folders that feed a type, in the form the client wants them. Empty
    /// means "do not narrow". The whole-server answer, and the ONLY answer a
    /// single-mode source ever gets, so its requests stay byte-for-byte what
    /// they always were.
    func folderScope(for type: MediaType) -> [String] {
        if let givenFolders { return givenFolders(type) }
        let modes = AppStorageKeys.subsonicModes
        guard modes.count > 1 else { return [] }
        return SourceLibraries.libraries(
            for: type, modes: modes,
            known: AppStorageKeys.subsonicKnownLibraries,
            assignment: AppStorageKeys.subsonicAssignment)
    }

    /// Alphabetical is the stable "browse all" order; the Music tab requests
    /// newest/frequent separately for its shelves. An empty folder list means
    /// "no narrowing", which is the whole-server answer. The shelf takes the
    /// list for all there is, so it is the whole one, not its first page.
    private func albums(musicFolderIds: [String]) async throws -> [LibraryItem] {
        guard let client else { return [] }
        let state = self.state
        let albums = try await client.wholeAlbumList(musicFolderIds: musicFolderIds)
        // The LIVE library refresh reaches the server too. Record the
        // check so a clean load is visible in the history (only the manual
        // "Sync Now" button used to leave a trace, via runLibrarySync).
        historyStore.noteChecked(.music)
        return remember(await Self.mapAlbums(albums), in: state)
    }

    /// Cache the items by id (for `AppSession.libraryItem(forId:)`) and pass them
    /// through unchanged; `state` is that of the account asked.
    @discardableResult
    private func remember(_ items: [LibraryItem], in state: SubsonicAccountState) -> [LibraryItem] {
        for item in items { state.itemsById[item.id] = item }
        return items
    }

    /// Resolve a music item by id for the Up-Next UI + cross-media
    /// auto-continue. Best-effort. An item never seen (browsed/played) yet is
    /// nil, which the callers already tolerate.
    func libraryItem(forId itemId: String) -> LibraryItem? {
        itemsById[itemId]
    }

    #if DEBUG
    /// UI-test seeding only (see UITestSeed). Makes items resolvable without a
    /// server so a queued album renders in the Up-Next UI.
    func _seedForUITest(_ items: [LibraryItem]) { for item in items { itemsById[item.id] = item } }
    #endif

    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
        let state = self.state
        state.asked.insert(itemId)
        return try await songDetail(itemId: itemId, in: state, with: client)
    }

    /// The detail with the songs learned, for a caller that asks for a page
    /// or a play (`fetchItemDetail`) and for a read of the progress alike.
    /// Asked of one client, and learned in the state of its account.
    private func songDetail(itemId: String, in state: SubsonicAccountState,
                            with client: SubsonicClient?) async throws -> LibraryItemDetail {
        #if DEBUG
        // Playback journeys (shuffle badge) need a resolvable detail.
        // One dummy track; the mini bar binds to the item, not the stream.
        if UITestSeed.isActive, let item = state.itemsById[itemId] {
            return LibraryItemDetail(
                id: itemId,
                media: LibraryItemMedia(
                    metadata: LibraryItemMetadata(
                        title: item.title, authorName: item.author, narratorName: nil,
                        seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                    duration: 60,
                    chapters: nil,
                    tracks: [ABSAudioTrack(index: 0, startOffset: 0, duration: 60,
                                           contentUrl: "https://seed.invalid/seed.mp3",
                                           metadata: nil)]),
                userMediaProgress: nil)
        }
        #endif
        guard let client else { throw SubsonicClient.SubsonicError.network }
        let server = Self.coverMemoServer
        // Album or playlist. Both become a multi-track item.
        let songs: [SubsonicSong]
        let title: String?
        let artist: String?
        let genre: String?
        var year: Int?
        var namesNoTitles = false
        if let albumId = Self.id(itemId, kind: "album"), let album = try await client.album(id: albumId) {
            songs = album.song ?? []; title = album.name; artist = album.artist; genre = album.genre
            year = album.year
        } else if let playlistId = Self.id(itemId, kind: "playlist"),
                  let pl = try await client.playlist(id: playlistId) {
            songs = pl.entry ?? []; title = pl.name; artist = nil; genre = nil
            namesNoTitles = DetailLoadPlan.namesNoTitles(count: pl.songCount, listed: songs.count, dropped: pl.entryDropped)
        } else if let songId = Self.id(itemId, kind: "song"),
                  let song = try await client.song(id: songId) {
            // Single song (top-songs tap-to-play): a one-track item.
            songs = [song]; title = song.title; artist = song.artist; genre = nil
        } else {
            throw SubsonicClient.SubsonicError.decoding
        }
        // The covers are kept per server, under the name of the one set up now.
        if state === self.state { learnCovers(songs, askedOf: server) }
        let (tracks, chapters, total) = Self.tracksAndChapters(from: songs)
        // Remember the songs + offsets so playback can scrobble each one.
        state.lists.songs[itemId] = tracks.map { ($0.contentUrl, $0.startOffset ?? 0) }
        // Per-track play counts ride along the detail. The album/playlist
        // "Top Songs" section ranks them client-side, no extra request.
        state.lists.playCounts[itemId] = songs.map(\.playCount)
        let media = LibraryItemMedia(
            metadata: LibraryItemMetadata(
                title: title, authorName: artist, narratorName: nil,
                seriesName: nil, genres: genre.map { [$0] },
                publishedYear: year.map { LenientString(String($0)) },
                description: nil
            ),
            duration: total,
            chapters: chapters,
            tracks: tracks
        )
        // Remember this item too, so a song played from an artist page
        // (never in the album grid) still resolves in the Up-Next queue.
        state.itemsById[itemId] = LibraryItem(id: itemId, media: media, addedAt: nil)
        // A playlist resumes from its server bookmark (cross-device). Without
        // it the title still plays from the place of this device, and the
        // detail says whether the server has none or did not answer.
        let resume = await playlistResumeProgress(itemId: itemId, total: total, in: state, with: client)
        return LibraryItemDetail(id: itemId, media: media, userMediaProgress: resume.progress, progressIsUnread: resume.isUnread,
                                 namesNoTitles: namesNoTitles)
    }

    /// The most-recent bookmark for a playlist, as a `MediaProgress` the player
    /// seeks to on open. Nil for non-playlists or when no usable bookmark exists.
    /// Which items get bookmark-based continue-listening: playlists and
    /// albums (in Booksonic mode each album IS a book). Same bookmark
    /// machinery for both.
    nonisolated static func continueScope(itemId: String) -> Bool {
        id(itemId, kind: "playlist") != nil || id(itemId, kind: "album") != nil
    }

    private func playlistResumeProgress(itemId: String, total: Double, in state: SubsonicAccountState,
                                        with client: SubsonicClient) async -> (progress: MediaProgress?, isUnread: Bool) {
        guard Self.continueScope(itemId: itemId), total > 0 else { return (nil, false) }
        let bookmarks: [SubsonicBookmark]
        do {
            bookmarks = try await loadBookmarks(in: state, with: client)
            state.bookmarksUnread.remove(itemId)
        } catch {
            state.bookmarksUnread.insert(itemId)
            Logger.music.error("BOOKMARK read failed item=\(itemId, privacy: .private(mask: .hash)) by=open reason=\(FailureReason.of(error), privacy: .public): no bookmark is written for it until a read succeeds")
            // "I do not know bookmarks" is an answer: there is no place.
            return (nil, !state.bookmarks.hasNone)
        }
        guard let songs = state.lists.songs[itemId],
              let pick = BookmarkProgressMath.resume(bookmarks: bookmarks, itemId: itemId,
                                                    songs: songs, stamp: Self.bookmarkStamp,
                                                    key: { Self.canonicalItemId($0) }) else { return (nil, false) }
        Logger.music.notice("BOOKMARK read item=\(itemId, privacy: .private(mask: .hash)) bookmarks=\(bookmarks.count) time=\(WholeNumber.logged(pick.time))s by=open")
        return (MediaProgress(
            currentTime: pick.time, duration: total,
            progress: min(max(pick.time / total, 0), 1),
            isFinished: ProgressMark.reachedEnd(position: pick.time, duration: total),
            lastUpdate: pick.stamp), false)
    }

    /// The moment a bookmark speaks for: changed, else created, else zero.
    nonisolated private static func bookmarkStamp(_ bookmark: SubsonicBookmark) -> Double {
        parseCreated(bookmark.changed) ?? parseCreated(bookmark.created) ?? 0
    }

    /// Songs → player material via the shared `MusicTrackAssembly`.
    private static func tracksAndChapters(from songs: [SubsonicSong])
        -> (tracks: [ABSAudioTrack], chapters: [ABSChapter], total: Double) {
        MusicTrackAssembly.build(songs.map {
            MusicTrackAssembly.Song(id: $0.id, title: $0.title,
                                    duration: Double($0.duration ?? 0), size: $0.size,
                                    contentType: $0.contentType, artist: $0.artist,
                                    coverArt: $0.coverArt)
        })
    }

    // MARK: - View-facing browse (Music tab)

    /// The neutral shelf → getAlbumList2 `type` mapping (provider vocabulary
    /// lives HERE, not in the protocol).
    nonisolated static func albumListType(for shelf: MusicShelf) -> String {
        switch shelf {
        case .newest: return "newest"
        case .frequent: return "frequent"
        case .recent: return "recent"
        case .byArtist: return "alphabeticalByArtist"
        case .alphabetical: return "alphabeticalByName"
        }
    }

    func albumShelf(shelf: MusicShelf, size: Int = 20) async throws -> [LibraryItem] {
        guard let client else { return [] }
        let state = self.state
        return remember(await Self.mapAlbums(
            try await client.albumList2(type: Self.albumListType(for: shelf), size: size,
                                        musicFolderIds: folderScope(for: .music))), in: state)
    }

    /// One page of the album catalog for a semantic sort (staged loading).
    func albumPage(sort: MusicSortOption, offset: Int, size: Int) async throws -> MusicPage<LibraryItem> {
        try await albumPageCounted(type: Self.albumListType(for: sort.shelf), offset: offset, size: size)
    }

    /// One page of the alphabetical album catalog (staged loading. The
    /// grid pages in 100s instead of one 500-album request).
    func albumPage(type: String = "alphabeticalByName", offset: Int, size: Int = 100) async throws -> [LibraryItem] {
        try await albumPageCounted(type: type, offset: offset, size: size).items
    }

    /// A page of albums with how many the server sent: albums without an id
    /// left it (`Identified`), and the next page starts behind what came.
    private func albumPageCounted(type: String, offset: Int, size: Int) async throws -> MusicPage<LibraryItem> {
        guard let client else { return [] }
        let state = self.state
        let page = try await client.albumList2Counted(type: type, size: size, offset: offset,
                                                      musicFolderIds: folderScope(for: .music))
        return MusicPage(items: remember(await Self.mapAlbums(page.items), in: state), received: page.received)
    }

    // MARK: Genres

    func genres() async throws -> [MusicGenre] {
        guard let client else { return [] }
        return try await client.genres().compactMap { genre in
            guard let name = genre.value else { return nil }
            return MusicGenre(name: name, songCount: genre.songCount, albumCount: genre.albumCount)
        }
    }

    func genreAlbums(genre: String, offset: Int, size: Int) async throws -> MusicPage<LibraryItem> {
        guard let client else { return [] }
        let state = self.state
        let page = try await client.albumsByGenre(genre: genre, size: size, offset: offset,
                                                  musicFolderIds: folderScope(for: .music))
        return MusicPage(items: remember(await Self.mapAlbums(page.items), in: state), received: page.received)
    }

    func genreSongs(genre: String, offset: Int, size: Int) async throws -> MusicPage<MusicTopSong> {
        guard let client else { return [] }
        let server = Self.coverMemoServer
        let page = try await client.songsByGenre(genre: genre, count: size, offset: offset,
                                                 musicFolderIds: folderScope(for: .music))
        learnCovers(page.items, askedOf: server)
        return MusicPage(items: page.items.map { MusicTopSong(item: Self.songItem(from: $0), albumName: $0.album) },
                         received: page.received)
    }

    func allArtists() async throws -> [MusicArtist] {
        guard let client else { return [] }
        return try await client.artists(musicFolderIds: folderScope(for: .music)).map(Self.domainArtist)
    }

    /// Albums of one artist as library items.
    func artistAlbums(artistId: String) async throws -> [LibraryItem] {
        guard let client else { return [] }
        return await Self.mapAlbums(try await client.artist(id: artistId)?.album ?? [])
    }

    func allPlaylists() async throws -> [MusicPlaylist] {
        guard let client else { return [] }
        return try await client.playlists().map(Self.domainPlaylist)
    }

    /// Create a server playlist; returns its namespaced item id when the
    /// server echoed the created playlist, else nil (the caller re-fetches).
    /// Without a client nothing was made, which throws.
    func createPlaylist(name: String) async throws -> String? {
        guard let client else { throw SubsonicClient.SubsonicError.network }
        let created = try await client.createPlaylist(name: name)
        return created.map { Self.itemId(playlistId: $0.id) }
    }

    /// The Subsonic song ids that a music item contributes when added to a
    /// playlist: a single song → itself; an album/playlist → all its tracks
    /// (the track `contentUrl` IS the song id. Same mapping used for scrobble).
    /// A playlist changes here and elsewhere, so it is asked each time; the
    /// rows its page shows (the songs of the state) stay what a removal is
    /// held against.
    func songIds(forItemId itemId: String) async -> [String] {
        if let songId = Self.id(itemId, kind: "song") { return [songId] }
        let state = self.state
        if let playlistId = Self.id(itemId, kind: "playlist") {
            guard let client else { MusicSongsFailure.notAsked(itemId: itemId); return [] }
            do {
                return try await client.playlist(id: playlistId)?.entry?.map(\.id) ?? []
            } catch {
                // The caller gets no songs and says so (`PlaylistPresenter.songs`).
                MusicSongsFailure.log(itemId: itemId, error)
                return []
            }
        }
        if let cached = state.lists.songs[itemId] { return cached.map(\.id) }
        await learnSongs(of: itemId)
        return state.lists.songs[itemId]?.map(\.id) ?? []
    }

    /// Asks for the songs of an item, learned in the state; a failure is said
    /// in the log, and the caller finds none.
    private func learnSongs(of itemId: String) async {
        do {
            _ = try await fetchItemDetail(itemId: itemId)
        } catch {
            MusicSongsFailure.log(itemId: itemId, error)
        }
    }

    /// The Subsonic song id for one track of an album/playlist item. Track lists
    /// and the songs of the state share the same ordering, so the row index maps directly.
    func songId(forItemId itemId: String, trackIndex: Int) async -> String? {
        let state = self.state
        if state.lists.songs[itemId] == nil { await learnSongs(of: itemId) }
        guard let songs = state.lists.songs[itemId], songs.indices.contains(trackIndex) else { return nil }
        return songs[trackIndex].id
    }

    /// Add songs to an existing server playlist. `playlistItemId` is a namespaced
    /// `sub:playlist:<id>`; the raw id is passed to Subsonic `updatePlaylist`.
    func addSongs(_ songIds: [String], toPlaylistItemId playlistItemId: String) async throws {
        guard let client, let rawId = Self.id(playlistItemId, kind: "playlist"), !songIds.isEmpty else { return }
        let state = self.state
        // The detail itself always re-fetches (fetchItemDetail is not
        // cached), so the track list refreshes on the next open on its own.
        // Also after a failure: a long list goes in parts, and some landed.
        defer { state.lists.forgetCard(of: rawId) }
        try await client.updatePlaylist(id: rawId, songIdsToAdd: songIds)
    }

    func renamePlaylist(itemId: String, newName: String) async throws {
        guard let client, let rawId = Self.id(itemId, kind: "playlist") else { return }
        try await client.renamePlaylist(id: rawId, name: newName)
    }

    func removeSongs(at indices: [Int], fromPlaylistItemId playlistItemId: String) async throws {
        guard let client, let rawId = Self.id(playlistItemId, kind: "playlist"), !indices.isEmpty else { return }
        // The songs of the rows shown, against the list as the server holds
        // it now: a position that no longer holds the same song is not sent.
        let state = self.state
        let shown = state.lists.songs[playlistItemId]
        let drawn = indices.map { index in shown.flatMap { $0.indices.contains(index) ? $0[index].id : nil } }
        let list = try await client.playlist(id: rawId)
        let current = list?.entry?.map(\.id) ?? []
        // A list that lost an entry for want of an id: every position after
        // it points at another song on the server. Refused with the same
        // sentence as a list that changed.
        guard PlaylistRemoval.mayRemove(dropped: list?.entryDropped ?? 0) else {
            Logger.music.notice("PLAYLIST remove refused: the list lost entries without an id")
            state.lists.songs[playlistItemId] = nil
            throw PlaylistRemoval.Changed()
        }
        guard PlaylistRemoval.stillAt(indices, drawn: drawn, current: current) else {
            Logger.music.notice("PLAYLIST remove refused: the list changed under the rows shown")
            state.lists.songs[playlistItemId] = nil
            throw PlaylistRemoval.Changed()
        }
        try await client.removePlaylistSongs(id: rawId, indices: indices)
        state.lists.forgetCard(of: rawId)
        state.lists.songs[playlistItemId] = nil   // stale order, fetched again on next use
    }

    func deletePlaylist(itemId: String) async throws {
        guard let client, let rawId = Self.id(itemId, kind: "playlist") else { return }
        let state = self.state
        try await client.deletePlaylist(id: rawId)
        state.lists.forgetCard(of: rawId)
        state.itemsById[itemId] = nil
    }

    /// The first up-to-4 DISTINCT album cover-art ids of a playlist for the
    /// 2×2 mosaic (the server's single playlist cover is deliberately ignored).
    /// Best-effort, cached per session.
    /// MusicProvider shape: item-id-based. The UI never handles raw ids.
    func playlistMosaicCoverIDs(forItemId itemId: String) async -> [String] {
        guard let rawId = Self.id(itemId, kind: "playlist") else { return [] }
        return await playlistMosaicCoverIDs(playlistRawId: rawId)
    }

    private func playlistMosaicCoverIDs(playlistRawId: String) async -> [String] {
        let state = self.state
        if let cached = state.lists.pictures[playlistRawId] { return cached }
        guard let client, let pl = await IndexRunLine.measured("mosaic", id: playlistRawId, {
            try await client.playlist(id: playlistRawId)
        }) ?? nil else { return [] }
        // Unique per ALBUM: per-song cover ids would build mosaics of
        // identical images.
        let ids = PlaylistPresentation.mosaicCoverIDs(
            (pl.entry ?? []).map { (albumKey: $0.albumId ?? $0.album, coverArt: $0.coverArt) })
        state.lists.pictures[playlistRawId] = ids
        return ids
    }

    /// Per-song artist names of the playlist. SAME getPlaylist
    /// fetch the mosaic uses, cached alongside it.
    func playlistArtistNames(forItemId itemId: String) async -> [String] {
        guard let rawId = Self.id(itemId, kind: "playlist") else { return [] }
        let state = self.state
        if let cached = state.lists.artistNames[rawId] { return cached }
        guard let client, let pl = await IndexRunLine.measured("playlistArtists", id: rawId, {
            try await client.playlist(id: rawId)
        }) ?? nil else { return [] }
        let names = (pl.entry ?? []).compactMap(\.artist)
        state.lists.artistNames[rawId] = names
        return names
    }

    /// Cover URL for a raw cover-art id (mosaic tiles use these, not
    /// `sub:` item ids).
    func coverURL(coverArtId: String, size: Int = 300) -> URL? {
        client?.mediaURL("getCoverArt", ["id": coverArtId, "size": String(size)])
    }

    // MARK: - OpenSubsonic metadata. Best-effort; empty is normal.

    func artistInfo(artistId: String) async -> MusicArtistInfo? {
        guard let client else { return nil }
        let info = await IndexRunLine.measured("artistInfo", id: artistId) {
            try await client.artistInfo(id: artistId)
        }
        return (info ?? nil).map(Self.domainArtistInfo)
    }

    func albumInfo(itemId: String) async -> MusicAlbumInfo? {
        guard let client, let albumId = Self.id(itemId, kind: "album") else { return nil }
        let info = await IndexRunLine.measured("albumInfo", id: albumId) {
            try await client.albumInfo(id: albumId)
        }
        return (info ?? nil).map(Self.domainAlbumInfo)
    }

    func album(ofSong songItemId: String) async throws -> LibraryItem? {
        guard let songId = Self.id(songItemId, kind: "song") else { return nil }
        guard let client else { throw SubsonicClient.SubsonicError.network }
        return try await client.song(id: songId).flatMap(Self.album(naming:))
    }

    /// The album a song names, as far as the song knows it; nil for a song
    /// without one.
    static func album(naming song: SubsonicSong) -> LibraryItem? {
        guard let albumId = song.albumId else { return nil }
        return LibraryItem(
            id: Self.itemId(albumId: albumId),
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: song.album, authorName: song.artist, narratorName: nil,
                    seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                duration: nil, chapters: nil, tracks: nil),
            addedAt: nil)
    }

    /// Top songs of an artist as playable one-song items. Subsonic's
    /// getTopSongs is addressed by NAME. The id resolves via the route
    /// cache (the artist page has the artist loaded) or one artist fetch.
    func topSongs(artistId: String, count: Int = 10) async -> [MusicTopSong] {
        guard let client else { return [] }
        let server = Self.coverMemoServer
        var name = state.searchedArtistsById[artistId]?.name
        if name == nil {
            name = (await IndexRunLine.measured("artistName", id: artistId) { try await client.artist(id: artistId) } ?? nil)?.name
        }
        guard let name, let songs = await IndexRunLine.measured("topSongs", id: artistId, {
            try await client.topSongs(artist: name, count: count)
        }) else { return [] }
        learnCovers(songs, askedOf: server)
        return songs.map { MusicTopSong(item: Self.songItem(from: $0), albumName: $0.album) }
    }

    /// The whole song list, sorted on the device: the Subsonic
    /// interface cannot sort all songs, so they are loaded once, kept
    /// through the `Ablage`, and afterwards only what is new is added
    /// (`SongCatalogRule`). The server is asked whether anything changed
    /// only when a list is opened from the top, not for every page.
    func songPage(offset: Int, size: Int, sort: MusicSortOption) async throws -> MusicPage<MusicTopSong> {
        guard let client else { return [] }
        let server = Self.coverMemoServer
        let catalog = try await songCatalog(client: client, opening: offset == 0)
        // The kept orders are those of the kept list: a list of a former
        // server is its caller's answer, and neither takes an order of the
        // next server nor leaves one.
        let isKept = songCatalogName == Self.songCatalogName(for: client) && songCatalogKept == catalog
        let sorted: [MusicTopSong]
        if isKept, let known = sortedSongs[sort] {
            sorted = known
        } else {
            sorted = SongOrder.sorted(catalog.entries.map(Self.topSong(from:)), by: sort)
            if isKept { sortedSongs[sort] = sorted }
        }
        let page = Array(sorted.dropFirst(offset).prefix(size))
        // Only the page shown learns its covers: the memory stays capped
        // however many songs the list holds.
        learnCoverArt(Self.pageCoverArt(page), askedOf: server)
        // Cut from the list on the device: a short page is its end.
        return MusicPage(page)
    }

    /// Each song of a page with the cover id the kept list names for it.
    nonisolated static func pageCoverArt(_ page: [MusicTopSong]) -> [(songId: String, coverArt: String?)] {
        page.compactMap { song in subParts(song.id).map { ($0.raw, song.coverArt) } }
    }

    /// When the kept song list was last loaded whole; the page says it.
    var songListWholeAt: Date? { songCatalogKept.map { Date(timeIntervalSince1970: $0.wholeAt) } }

    private var songCatalogKept: SongCatalog?
    private var songCatalogName: String?
    private var songCatalogCheckedAt: Date?
    /// The fetch of the list that runs, by its server's name: a second call
    /// for the same server awaits it instead of fetching beside it.
    private var songCatalogRunning: (run: Int, name: String, task: Task<SongCatalog, Error>)?
    private var songCatalogRuns = 0
    private var sortedSongs: [MusicSortOption: [MusicTopSong]] = [:]

    nonisolated static func songCatalogName(for client: SubsonicClient) -> String {
        songCatalogName(forAddress: client.baseURL, user: client.username)
    }

    /// The kept list's name from a server address and a user: the client's
    /// own, or the stored ones read the way the client reads them, so the
    /// list can be found while music is off on this device. The list holds
    /// the user's play counts and folders, so each user has one; names are
    /// compared as `ServerAddressSwitch.isAccountSwitch` does.
    nonisolated static func songCatalogName(forAddress url: URL, user: String) -> String {
        let name = user.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "song-catalog-\(PodcastIdentity.stableHash(url.absoluteString + "\n" + name)).json"
    }

    /// The name a list was kept under by the address alone. It does not say
    /// whose list it is, so it is never read, only removed.
    nonisolated static func songCatalogNameWithoutUser(forAddress url: URL) -> String {
        "song-catalog-\(PodcastIdentity.stableHash(url.absoluteString)).json"
    }

    /// The stored server address as the client would take it, or nil.
    nonisolated static var storedServerAddress: URL? {
        serverAddress(AppStorageKeys.subsonicServerURLValue)
    }

    /// A typed server address, by the client's one reading.
    nonisolated static func serverAddress(_ setting: String) -> URL? {
        SubsonicClient.address(setting)
    }

    /// The kept song list holds raw song ids. After the server gave its songs
    /// new ids it would hand out old ones for up to a week, so it goes, and
    /// the next opening loads it whole. The list is found by the stored
    /// address, so this works while music is off here.
    enum SongListDrop: Equatable {
        /// The list is gone; whether one was held.
        case dropped(held: Bool)
        /// No address to find a list by: nothing this device can drop.
        case noAddress
        /// The list stayed on the disk.
        case stayed
    }

    @discardableResult
    func forgetSongCatalog() async -> SongListDrop {
        await forgetSongCatalog(at: client?.baseURL ?? Self.storedServerAddress,
                                user: client?.username ?? AppStorageKeys.subsonicUsernameValue)
    }

    /// The same for a given address; a witness hands in its own removal
    /// (nil: the documents store).
    func forgetSongCatalog(at address: URL?, user: String = AppStorageKeys.subsonicUsernameValue,
                           removing: ((String) async throws -> Void)? = nil) async -> SongListDrop {
        guard let address else { return .noAddress }
        let name = Self.songCatalogName(forAddress: address, user: user)
        let held = songCatalogKept != nil || FileManager.default.fileExists(atPath: Ablage.documents.url(for: name).path)
        songCatalogKept = nil
        songCatalogName = nil
        songCatalogCheckedAt = nil
        sortedSongs = [:]
        do {
            if let removing {
                try await removing(name)
            } else {
                try await Ablage.documents.remove(name: name)
            }
        } catch {
            Logger.music.error("SONGS kept list not removed reason=\(FailureReason.of(error), privacy: .public)")
            return .stayed
        }
        return .dropped(held: held)
    }

    /// The kept song list's step in the Navidrome rekey pass: the list is this
    /// provider's own cache, so the provider names it. A list that stayed
    /// keeps the pass open; without an address there is no list to drop.
    static var songListRekeyStep: NavidromeRekeyRun.Step {
        NavidromeRekeyRun.Step(name: "songlist", outcome: { _ in
            Self.songListOutcome(await Self.shared.forgetSongCatalog())
        })
    }

    /// What the song list's answer means for the pass.
    nonisolated static func songListOutcome(_ drop: SongListDrop) -> NavidromeRekeyRun.Outcome {
        switch drop {
        case .dropped(let held): .done(changed: held ? 1 : 0, total: 1)
        case .noAddress: .notHere(reason: "no server address")
        case .stayed: .notNow
        }
    }

    /// The list for `client`'s server; a fetch for the same server that runs
    /// already is awaited: side by side, the later would overwrite the list.
    private func songCatalog(client: SubsonicClient, opening: Bool) async throws -> SongCatalog {
        let name = Self.songCatalogName(for: client)
        if let running = songCatalogRunning, running.name == name { return try await running.task.value }
        songCatalogRuns += 1
        let run = songCatalogRuns
        let task = Task { try await self.songCatalogNow(client: client, opening: opening) }
        songCatalogRunning = (run, name, task)
        defer { if songCatalogRunning?.run == run { songCatalogRunning = nil } }
        return try await task.value
    }

    /// The song list this device kept under `name`.
    private func keptSongList(_ name: String) async -> SongCatalog? {
        if let givenSongList { return await givenSongList(name) }
        return await Ablage.documents.load(SongCatalog.self, name: name).value
    }

    private func songCatalogNow(client: SubsonicClient, opening: Bool) async throws -> SongCatalog {
        let name = Self.songCatalogName(for: client)
        if name != songCatalogName {
            songCatalogName = name
            let loaded = await keptSongList(name)
            // Another server can have taken its place during the read: then
            // the list stands nowhere.
            if songCatalogName == name {
                songCatalogKept = loaded
                songCatalogCheckedAt = nil
                sortedSongs = [:]
            }
            do {
                try await Ablage.documents.remove(name: Self.songCatalogNameWithoutUser(forAddress: client.baseURL))
            } catch {
                Logger.music.error("SONGS list without a user not removed reason=\(FailureReason.of(error), privacy: .public)")
            }
        }
        // A list read from other folders than the music's now is no answer.
        let folders = folderScope(for: .music).sorted()
        // Only this server's own: another one's can stand there by now.
        var held = songCatalogName == name ? songCatalogKept : nil
        let fits = held.map { SongCatalogRule.fits($0, folders: folders) } ?? true
        if fits, let held, !opening { return held }
        if fits, let held, let checked = songCatalogCheckedAt,
           Date().timeIntervalSince(checked) < 60 { return held }
        let status: SubsonicScanStatus?
        do {
            status = try await client.scanStatus()
        } catch {
            // Not a failure of the list: the rule then keeps the list for a
            // day and loads it whole after that.
            Logger.music.notice("SONGS scan status not read reason=\(FailureReason.of(error), privacy: .public)")
            status = nil
        }
        let now = Date().timeIntervalSince1970
        // The count is the whole server's: it tells a change, and only for
        // a list of the whole server how long the list should be.
        let expected = folders.isEmpty ? status?.count : nil
        // And again: the status was asked meanwhile.
        held = songCatalogName == name ? songCatalogKept : nil
        let step = SongCatalogRule.step(kept: fits ? held : nil, count: status?.count,
                                        lastScan: status?.lastScan, now: now)
        let next: SongCatalog
        do {
            switch step {
            case .keep:
                // The rule keeps only a list it was given.
                guard let held else { throw SubsonicClient.SubsonicError.decoding }
                next = held
            case .whole:
                next = try await wholeSongCatalog(client: client, folders: folders, kept: fits ? held : nil,
                                                  status: status, now: now)
            case .addNew(let since):
                next = try await songCatalogAddingNew(client: client, folders: folders, since: since, status: status)
            }
        } catch {
            Logger.music.error("SONGS \(String(describing: step), privacy: .public) failed reason=\(FailureReason.of(error), privacy: .public) kept=\(held?.entries.count ?? 0)")
            // A kept list of these folders stays, and the page says how old
            // it is; without one the failure goes to the page as a sentence.
            if fits, let held { return held }
            throw error
        }
        // A list fetched before the server changed is its caller's answer
        // and lands nowhere.
        guard SongCatalogRule.lands(fetchedFor: name, current: songCatalogName ?? "") else {
            Logger.music.notice("SONGS list of a former server not kept entries=\(next.entries.count)")
            return next
        }
        // A whole list shorter than the server counts broke off early: the
        // held one stays, and the short lists in a row are counted with it;
        // the third in a row is taken (`SongCatalogRule.afterWhole`). A held
        // list of other folders never stays.
        if case .whole = step, fits, let kept = songCatalogKept {
            let shortBefore = kept.shortWholes ?? 0
            let decision = SongCatalogRule.afterWhole(fetched: next.entries.count, serverCount: expected,
                                                      shortBefore: shortBefore)
            if !decision.replaces {
                var counted = kept
                counted.shortWholes = decision.short
                songCatalogKept = counted
                do {
                    try await Ablage.documents.save(counted, name: name)
                } catch {
                    Logger.music.error("SONGS save failed reason=\(FailureReason.of(error), privacy: .public)")
                }
                Logger.music.notice("SONGS whole list short, kept entries=\(next.entries.count) serverCount=\(status?.count ?? -1) kept=\(kept.entries.count) shortInARow=\(decision.short)")
                return counted
            }
            if !SongCatalogRule.replaces(fetched: next.entries.count, serverCount: expected) {
                Logger.music.notice("SONGS whole list short \(SongCatalogRule.shortWholesTaken) times in a row, taken entries=\(next.entries.count) serverCount=\(status?.count ?? -1)")
            }
        }
        songCatalogCheckedAt = Date()
        if next != songCatalogKept {
            songCatalogKept = next
            sortedSongs = [:]
            do {
                try await Ablage.documents.save(next, name: name)
            } catch {
                Logger.music.error("SONGS save failed reason=\(FailureReason.of(error), privacy: .public)")
            }
        }
        Logger.music.notice("SONGS step=\(String(describing: step), privacy: .public) entries=\(next.entries.count) serverCount=\(status?.count ?? -1)")
        return next
    }

    /// Every song of the server, or of `folders` one after the other, page
    /// by page of `search3`, each song once. A page that fails fails the
    /// whole load: half a list is never kept as if it were the list.
    private func wholeSongCatalog(client: SubsonicClient, folders: [String], kept: SongCatalog?,
                                  status: SubsonicScanStatus?, now: Double) async throws -> SongCatalog {
        let pageSize = 500
        var entries: [SongCatalog.Entry] = []
        var held: Set<String> = []
        var dropped = 0
        for folderId in folders.isEmpty ? [nil] : folders.map(Optional.some) {
            var offset = 0
            var inFolder: Set<String> = []
            while true {
                let page = try await client.songList(offset: offset, size: pageSize, musicFolderId: folderId)
                entries += page.items.filter { held.insert($0.id).inserted }.map(Self.catalogEntry(from:))
                dropped += page.dropped
                // The page ends at what came: one that lost a song for want of
                // an id is no last page.
                if page.received < pageSize { break }
                // A full page with nothing new in this folder: the server
                // ignores the offset. A song another folder holds as well is
                // new here.
                let fresh = page.items.filter { inFolder.insert($0.id).inserted }
                if fresh.isEmpty, !page.items.isEmpty { break }
                offset += pageSize
            }
        }
        // A list that lost songs is not the whole list: it adds and
        // removes nothing.
        if var added = SongCatalogRule.afterDroppedWhole(entries, dropped: dropped, kept: kept,
                                                         count: status?.count, lastScan: status?.lastScan) {
            Logger.music.notice("SONGS whole list lost \(dropped) songs without an id, added to the kept list")
            added.folders = folders.isEmpty ? nil : folders
            return added
        }
        return SongCatalog(entries: entries, wholeAt: now,
                           serverCount: status?.count, serverLastScan: status?.lastScan,
                           folders: folders.isEmpty ? nil : folders)
    }

    /// The albums added since the newest song the list holds, newest first,
    /// with their songs. More than twenty pages of new albums is a new
    /// library rather than an addition, and loads whole.
    private func songCatalogAddingNew(client: SubsonicClient, folders: [String], since: Double,
                                      status: SubsonicScanStatus?) async throws -> SongCatalog {
        guard let kept = songCatalogKept else {
            return try await wholeSongCatalog(client: client, folders: folders, kept: nil,
                                              status: status, now: Date().timeIntervalSince1970)
        }
        let pageSize = 50
        var fresh: [SongCatalog.Entry] = []
        everyFolder: for folderId in folders.isEmpty ? [nil] : folders.map(Optional.some) {
            for page in 0..<20 {
                let albums = try await client.albumListPage(type: "newest", size: pageSize, offset: page * pageSize,
                                                            musicFolderId: folderId)
                let newer = albums.items.filter { (SongOrder.seconds($0.created) ?? 0) > since }
                for album in newer {
                    let songs = try await client.album(id: album.id)?.song ?? []
                    fresh += songs.map(Self.catalogEntry(from:))
                }
                // The page ends at what came, not at what stayed.
                if newer.count < albums.items.count || albums.received < pageSize { continue everyFolder }
            }
            return try await wholeSongCatalog(client: client, folders: folders, kept: kept,
                                              status: status, now: Date().timeIntervalSince1970)
        }
        return SongCatalogRule.adding(fresh, to: kept, count: status?.count, lastScan: status?.lastScan)
    }

    nonisolated static func catalogEntry(from song: SubsonicSong) -> SongCatalog.Entry {
        SongCatalog.Entry(id: song.id, title: song.title, artist: song.artist, album: song.album,
                          albumId: song.albumId, duration: song.duration, created: song.created,
                          played: song.played, playCount: song.playCount, coverArt: song.coverArt)
    }

    nonisolated static func topSong(from entry: SongCatalog.Entry) -> MusicTopSong {
        let item = LibraryItem(
            id: itemId(songId: entry.id),
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: entry.title, authorName: entry.artist, narratorName: nil,
                    seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                duration: entry.duration.map(Double.init), chapters: nil, tracks: nil),
            addedAt: nil)
        return MusicTopSong(item: item, albumName: entry.album,
                            addedAt: SongOrder.seconds(entry.created),
                            lastPlayedAt: SongOrder.seconds(entry.played),
                            playCount: entry.playCount, coverArt: entry.coverArt)
    }

    /// One Subsonic song → a playable single-track `sub:song:` library item.
    /// The shared mapping used by top-songs and by shuffle-play.
    nonisolated static func songItem(from song: SubsonicSong) -> LibraryItem {
        LibraryItem(
            id: itemId(songId: song.id),
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: song.title, authorName: song.artist, narratorName: nil,
                    seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                duration: song.duration.map(Double.init), chapters: nil, tracks: nil),
            addedAt: nil)
    }

    /// Shuffle-play: the album/playlist's songs as individual playable items (so
    /// they can be played in a shuffled ORDER through the Up-Next queue, one song
    /// = one entry). A single song resolves to itself. Items are cached in
    /// the state so the queue's auto-continue can resolve each id.
    func songItems(forItemId itemId: String) async -> [LibraryItem] {
        #if DEBUG
        // The shuffle-badge journey needs a playable pool. The
        // seeded song stands in for any album/playlist id.
        if UITestSeed.isActive { return [UITestSeed.seedSong] }
        #endif
        guard let client else { MusicSongsFailure.notAsked(itemId: itemId); return [] }
        let server = Self.coverMemoServer
        let state = self.state
        var songs: [SubsonicSong] = []
        do {
            if let albumId = Self.id(itemId, kind: "album") {
                songs = try await client.album(id: albumId)?.song ?? []
            } else if let playlistId = Self.id(itemId, kind: "playlist") {
                songs = try await client.playlist(id: playlistId)?.entry ?? []
            } else if let songId = Self.id(itemId, kind: "song") {
                songs = try await client.song(id: songId).map { [$0] } ?? []
            }
        } catch {
            // The caller gets no songs and says so (`ShufflePlayButton`).
            MusicSongsFailure.log(itemId: itemId, error)
        }
        learnCovers(songs, askedOf: server)
        return remember(songs.map(Self.songItem(from:)), in: state)
    }

    /// Shuffle-play the WHOLE library: a random pool of songs across the active
    /// server as playable items (cached like `songItems`). The final order is set
    /// by the shared `MediaShuffle` at the call site. This only supplies the pool.
    func shuffleLibrarySongItems(limit: Int = 100) async -> [LibraryItem] {
        guard let client else { MusicSongsFailure.notAsked(itemId: providerId); return [] }
        let state = self.state
        let server = Self.coverMemoServer
        let songs: [SubsonicSong]
        do {
            songs = try await client.randomSongs(size: limit, musicFolderIds: folderScope(for: .music))
        } catch {
            MusicSongsFailure.log(itemId: providerId, error)
            return []
        }
        learnCovers(songs, askedOf: server)
        return remember(songs.map(Self.songItem(from:)), in: state)
    }

    /// OpenSubsonic lyrics for a stored song id, through the door like
    /// every stored id. Best variant as `SongLyrics`; nil when the server
    /// says it has none, a throw when it did not answer.
    func lyrics(songId: String) async throws -> SongLyrics? {
        guard let client else { throw SubsonicClient.SubsonicError.network }
        do {
            return Self.songLyrics(fromStructured: try await client.lyrics(songId: Self.serverId(songId)))
        } catch where SubsonicClient.saysNotThere(error) {
            // bearable, because the server itself says there are none.
            return nil
        }
    }

    // MARK: - Favorites (star)

    /// Whether an album item is starred; loads the starred set once and caches it.
    func isStarred(itemId: String) async -> Bool? { await albumIsFavourite(itemId: itemId) }

    /// Sets the album's starred state on the server; the cached set follows
    /// only what the server took (`AlbumFavourites`).
    func setStar(itemId: String, starred: Bool) async throws {
        try await setAlbumFavourite(itemId: itemId, on: starred)
    }


    // MARK: - Media

    func coverURL(forItemId itemId: String) -> URL? {
        coverURL(forItemId: itemId, canonical: Self.idsAreCanonical)
    }

    /// The cover address in either id form. A download's cover was kept
    /// under the address of the old form; when the download moves to the
    /// new id, its cover is renamed from the one to the other.
    func coverURL(forItemId itemId: String, canonical: Bool) -> URL? {
        guard let client, let id = Self.rawId(itemId, canonical: canonical) else { return nil }
        // A song asks the cover its server named for it; its own id only
        // while none is known.
        let cover = Self.subParts(itemId)?.kind == "song" ? (songCoverMemo.coverArt(of: id) ?? id) : id
        return client.mediaURL("getCoverArt", ["id": cover, "size": "600"])
    }

    /// What the server named as each song's cover, read once per server.
    private var songCoverStore: SongCoverArtMemo?
    private var songCoverMemo: SongCoverArtMemo {
        if let memo = songCoverStore { return memo }
        let memo = SongCoverArtMemo.load(server: Self.coverMemoServer)
        songCoverStore = memo
        return memo
    }
    nonisolated private static var coverMemoServer: String {
        "\(AppStorageKeys.subsonicServerURLValue)|\(AppStorageKeys.subsonicUsernameValue)"
    }

    /// Learns the cover each song names (`SongCoverArtMemo`), written once
    /// per answer. A song a download holds as its own entry takes its kept
    /// cover to the new address (`moveKeptCover`). `server` is the one that
    /// was asked (`coverMemoServer`, read before the question): an answer
    /// that comes after a change of server stays with the server it is from.
    private func learnCovers(_ songs: [SubsonicSong], askedOf server: String) {
        learnCoverArt(songs.map { ($0.id, $0.coverArt) }, askedOf: server)
    }

    /// The same for song ids and the cover ids named for them.
    private func learnCoverArt(_ songs: [(songId: String, coverArt: String?)], askedOf server: String) {
        guard client != nil, !songs.isEmpty else { return }
        guard server == Self.coverMemoServer else {
            Logger.music.notice("COVER song covers of a former server not kept: \(songs.count)")
            return
        }
        var memo = songCoverMemo
        var changed: [(itemId: String, old: URL?, new: URL?)] = []
        let downloads = DownloadManager.shared
        for song in songs {
            let itemId = Self.itemId(songId: song.songId)
            let old = coverURL(forItemId: itemId)
            // Before the scan of the downloads every song is kept: the trim
            // cannot tell yet which cover a download holds.
            guard case .learned = memo.learn(songId: song.songId, coverArt: song.coverArt,
                                             keeps: { !downloads.hasScanned
                                                 || downloads.downloadedItemIds.contains(Self.itemId(songId: $0)) })
            else { continue }
            songCoverStore = memo
            changed.append((itemId, old, coverURL(forItemId: itemId)))
        }
        guard !changed.isEmpty else { return }
        memo.save()
        Task {
            // The downloads are known only after their scan.
            await downloads.ensureScanned()
            let moving = changed.filter { downloads.downloadedItemIds.contains($0.itemId) }
            guard !moving.isEmpty else { return }
            Logger.music.notice("COVER song downloads take their cover id: \(moving.count)")
            for move in moving { await Self.moveKeptCover(from: move.old, to: move.new) }
        }
    }

    /// Songs a pass of `learnSongCovers` is asking right now, so a card and
    /// a page showing the same list do not ask a song twice.
    private var songCoversAsking: Set<String> = []
    /// Songs the server gave no answer for in this session, skipped by the
    /// next passes. On the main actor with the provider; at most
    /// `UnansweredSongs.cap` ids, emptied on another server and on sign out.
    private var songCoversUnanswered = UnansweredSongs(server: "")
    /// How many songs one pass asks at most. Chosen: a long list learns its
    /// covers over several appearances instead of in one burst.
    static let songCoverPassLimit = 60

    /// Asks the server each song of `itemIds` whose cover it has not named
    /// yet, one `getSong` per song, and learns the answers. For entries met
    /// nowhere else, a device playlist's: their own id names no cover on
    /// every server. True when the memory learned something.
    func learnSongCovers(itemIds: [String]) async -> Bool {
        guard let client else { return false }
        let memo = songCoverMemo
        let server = Self.coverMemoServer
        songCoversUnanswered = songCoversUnanswered.belonging(to: server)
        let missing = UnansweredSongs.toAsk(itemIds.compactMap { Self.id($0, kind: "song") },
                                            known: { memo.coverArt(of: $0) != nil }, asking: songCoversAsking,
                                            unanswered: songCoversUnanswered, limit: Self.songCoverPassLimit)
        guard !missing.isEmpty else { return false }
        songCoversAsking.formUnion(missing)
        defer { songCoversAsking.subtract(missing) }
        var songs: [SubsonicSong] = []
        var silent: [String] = []
        for songId in missing where !Task.isCancelled {
            do {
                if let song = try await client.song(id: songId) {
                    songs.append(song)
                } else {
                    silent.append(songId)
                }
            } catch {
                // Only the server's own reply notes a song. A cancelled pass
                // or a question the network does not carry ends the pass and
                // notes nothing, so the rest is asked on the next appearance;
                // the log says why, a cancelled pass needs no line.
                guard SubsonicClient.isServersAnswer(error) else {
                    if !error.isCancellation {
                        Logger.music.notice("COVER song cover pass ends reason=\(SubsonicClient.logName(error), privacy: .public)")
                    }
                    break
                }
                silent.append(songId)
            }
        }
        // A sign out or another server during the pass leaves the answers
        // to the server that was asked.
        if songCoversUnanswered.server == server { songCoversUnanswered.note(silent) }
        let before = songCoverMemo
        learnCovers(songs, askedOf: server)
        let learned = songCoverMemo != before
        Logger.music.notice("COVER song covers asked \(missing.count), answered \(songs.count), learned \(learned)")
        return learned
    }

    /// A downloaded song's cover address changed: the kept cover takes the
    /// new address and stays the last candidate until the server's picture
    /// under it arrives (`Artwork.invalidate`), so the song never stands
    /// without its cover.
    private static func moveKeptCover(from old: URL?, to new: URL?) async {
        guard let new else { return }
        Artwork.rename(from: old, to: new)
        Artwork.invalidate(new)
        await Artwork.persist(new)
    }

    /// A download moved from the old id to the new one: its persistent cover
    /// takes the address of the new form at once, without the network (it
    /// was kept under the old form's address, which the next sweep would
    /// demote). Handed to `DownloadManager.rekey` by the rekey pass, which
    /// asks `canRenameCovers` first.
    static func renameCover(ofMovedDownload oldId: String, to newId: String) {
        let provider = shared
        guard let old = provider.coverURL(forItemId: oldId, canonical: false),
              let new = provider.coverURL(forItemId: newId, canonical: true) else {
            Logger.library.notice("REKEY cover not renamed: no cover address without the music client")
            return
        }
        Artwork.rename(from: old, to: new)
    }

    /// Whether both addresses of a moved download's cover can be built now.
    /// `coverURL(forItemId:canonical:)` builds them through the client's
    /// `mediaURL` and gives nil without a client, so no rename can happen
    /// before the music client exists.
    static var canRenameCovers: Bool { shared.client != nil }

    func streamURL(forContentPath contentPath: String) -> URL? {
        // contentPath is a Subsonic song id, possibly stored before the
        // server gave its songs new ids.
        client?.mediaURL("stream", ["id": Self.serverId(contentPath)])
    }

    // MARK: - Progress (scrobble + playlist continue-listening via bookmarks)

    /// Continue-listening for playlists and albums (`continueScope`). Server
    /// bookmarks are the source of truth (cross-device); without one the
    /// local per-second position backups answer. Throws when neither the
    /// bookmarks nor the playlists read.
    func fetchAllProgress() async throws -> [String: BookProgress] {
        #if DEBUG
        // The mixed-continue journey needs a seeded music entry.
        if UITestSeed.isActive { return UITestSeed.seedMusicContinue }
        #endif
        guard let client else {
            self.state.standsAnswered = false
            self.state.standsUnread = []
            return [:]
        }
        let state = self.state
        var unanswered: Error?
        do {
            let bookmarks = try await loadBookmarks(in: state, with: client)
            let read = await playlistProgress(from: bookmarks, in: state, with: client)
            state.standsUnread = read.unread
            state.standsAnswered = true
            // Who asked for all of them compares each with its own place.
            state.bookmarksUnread = state.bookmarksUnread.filter { read.unread.contains(Self.canonicalItemId($0)) }
            if !read.stands.isEmpty {
                guard !read.unread.isEmpty else { return read.stands }
                // An item whose songs did not come keeps its place here.
                let own = await localPlaylistProgress(in: state, with: client).stands
                    .filter { read.unread.contains(Self.canonicalItemId($0.key)) }
                return read.stands.merging(own) { server, _ in server }
            }
        } catch {
            if error.isCancellation { throw error }
            Logger.music.error("BOOKMARK read failed by=progress reason=\(FailureReason.of(error), privacy: .public): the local positions answer")
            // Before the next wait: another read may answer meanwhile.
            state.standsAnswered = state.bookmarks.hasNone
            state.standsUnread = []
            // A server that says it has none did answer.
            if !state.bookmarks.hasNone { unanswered = error }
        }
        let local = await localPlaylistProgress(in: state, with: client)
        // The server answered nothing: the caller keeps what it had, and
        // the positions of this device go along as its own.
        if let unanswered, !local.answered { throw ProgressUnread(own: local.stands, cause: unanswered) }
        return local.stands
    }

    /// Whether the last `fetchAllProgress` says what the server holds of
    /// `itemId`: no for an item with a bookmark whose songs did not come.
    /// While the bookmarks did not read at all, right after the start of the
    /// app too, no place of an album or playlist is known; a server that has
    /// none ends that wait (`BookmarkAnswer`), a source switched off too,
    /// but not one whose sign-in cannot be read.
    func progressKnown(itemId: String) async -> Bool {
        if client != nil || accessUnknown, Self.continueScope(itemId: itemId), !state.standsAnswered { return false }
        return !state.standsUnread.contains(Self.canonicalItemId(itemId))
    }

    /// Scrobble each song as it starts (play counts) AND, for playlists, bookmark
    /// the current position so it can be resumed later / on another device.
    /// Called ~every 30 s and on pause/seek, so the position stays fresh.
    /// A place the server did not take throws, so the caller keeps it as
    /// waiting; a single song and a server without bookmarks have none.
    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
        guard let client else {
            // Switched off, nothing is owed; a sign-in that cannot be read
            // yet owes the place.
            if accessUnknown { throw SubsonicClient.SubsonicError.network }
            return
        }
        do {
            try await write(itemId: itemId, currentTime: currentTime, duration: duration, isFinished: isFinished,
                            in: state, with: client)
        } catch {
            throw MusicAccountSwitch.failure(error, writing: (client.baseURL.absoluteString, client.username),
                                             stored: (AppStorageKeys.subsonicServerURLValue, AppStorageKeys.subsonicUsernameValue))
        }
    }

    /// The whole write goes through the one client it began with, and knows
    /// the songs of that client's account: another one may take the place
    /// while it waits.
    private func write(itemId: String, currentTime: Double, duration: Double, isFinished: Bool,
                       in state: SubsonicAccountState, with client: SubsonicClient) async throws {
        if state.scrobbles.songs(of: itemId, learned: state.lists.songs[itemId]) == nil {
            // Not learned in this run (a stand out of the queue), or
            // forgotten by a reload of the settings before the first call.
            _ = try await songDetail(itemId: itemId, in: state, with: client)
        }
        guard let songs = state.scrobbles.songs(of: itemId, learned: state.lists.songs[itemId]),
              let song = ScrobbleTurn.song(at: currentTime, in: songs) else {
            // Taken for sent, the place would be lost: it waits instead.
            Logger.music.error("BOOKMARK write held item=\(itemId, privacy: .private(mask: .hash)): the server names no song for it")
            throw SubsonicClient.SubsonicError.network
        }
        // What was heard while the songs were unknown was heard before.
        countHeard(itemId: itemId, among: songs, in: state, with: client)
        // Scrobble once per song change (play counts), by the one rule.
        if state.asked.contains(itemId) {
            let run = Self.run(of: song, at: currentTime, duration: duration, among: songs)
            let send = counter(by: client)
            Self.logRefused(await state.scrobbles.count(song, offset: run.offset, length: run.length, in: itemId, send: send))
        }
        // Continue-listening bookmark for playlists and albums; a Booksonic
        // book IS an album, so its stand travels between devices the same
        // way. The position is WITHIN the current
        // song (same (id, start) offset arithmetic as the scrobble);
        // the item id rides in the comment as context.
        guard Self.continueScope(itemId: itemId) else { return }
        // Opened while the bookmarks did not read: the stand of another
        // device was never seen, so nothing is written until they read. A
        // place they name then was compared by nobody, unless this device
        // sent it: the new one waits in the queue, which compares.
        if state.bookmarksUnread.contains(itemId) {
            do {
                let place = BookmarkProgressMath.resume(
                    bookmarks: try await loadBookmarks(in: state, with: client), itemId: itemId,
                    songs: state.lists.songs[itemId] ?? songs, stamp: Self.bookmarkStamp, key: { Self.canonicalItemId($0) })
                let sent = SyncRules.DeviceStand(ListeningStore.flushed(itemId))
                if let place, !SyncRules.entryIsOurs(serverTime: place.time, sent: sent, standMs: .infinity, markedElsewhere: false) {
                    throw SubsonicClient.SubsonicError.network
                }
                state.bookmarksUnread.remove(itemId)
            } catch {
                Logger.music.error("BOOKMARK write held item=\(itemId, privacy: .private(mask: .hash)): the bookmarks do not read or name a place nobody compared reason=\(FailureReason.of(error), privacy: .public)")
                // A server that answers it knows no bookmarks owes none.
                if state.bookmarks.hasNone { return }
                throw error
            }
        }
        // Moving to a new song → drop the previous song's bookmark so at most one
        // lingers per item (resume is unaffected. The fetch picks the most
        // recent). Best-effort; a song shared across playlists is a rare edge.
        let marked = state.songsInstead[itemId].flatMap { $0.refused == song.id ? ScrobbleTurn.song(at: currentTime, in: $0.songs) : nil } ?? song
        if let prev = state.lastBookmarkedSong[itemId], Self.serverId(prev) != Self.serverId(marked.id) {
            do {
                try await client.deleteBookmark(songId: Self.serverId(prev))
            } catch {
                Logger.music.notice("BOOKMARK of the song before stays song=\(prev, privacy: .private(mask: .hash)) reason=\(FailureReason.of(error), privacy: .public)")
            }
        }
        state.lastBookmarkedSong[itemId] = marked.id
        // The line says what happened, and the failure goes on to the
        // caller: a refused write is no write, and its place waits in the
        // queue, which asks this server for it.
        do {
            do {
                try await writeBookmark(marked, at: currentTime, of: itemId, with: client)
            } catch where SubsonicClient.saysNotThere(error) {
                // The answer is about the song. Whether the title is still
                // there, and with which songs, only its own question says.
                let songs = try await songsNow(of: itemId, with: client)
                guard let now = ScrobbleTurn.song(at: currentTime, in: songs),
                      Self.serverId(now.id) != Self.serverId(marked.id) else { throw error }
                try await writeBookmark(now, at: currentTime, of: itemId, with: client)
                state.songsInstead[itemId] = (song.id, songs)
                state.lastBookmarkedSong[itemId] = now.id
            }
        } catch {
            Logger.music.error("BOOKMARK write failed item=\(itemId, privacy: .private(mask: .hash)) reason=\(FailureReason.of(error), privacy: .public)")
            throw error
        }
    }

    /// Counts the song though the place of its title waits for the server's
    /// bookmarks. The place that goes out later finds the song booked. The
    /// state and the client are taken now: a sign-in after this call gets
    /// nothing of it. A downloaded title whose songs the server did not name
    /// yet asks for them once, and what is heard until the answer waits in
    /// its order. A failed question ends that wait, so it never outgrows one
    /// question; the next call asks again.
    func countPlay(itemId: String, currentTime: Double, duration: Double) {
        guard let client else { return }
        let state = self.state
        let isAsking = state.heard[itemId] != nil
        state.heard[itemId, default: []].append((currentTime, duration))
        if let songs = state.scrobbles.songs(of: itemId, learned: state.lists.songs[itemId]) {
            countHeard(itemId: itemId, among: songs, in: state, with: client)
            return
        }
        guard !isAsking else { return }
        Task {
            var learned: [ScrobbleTurn.Song]?
            do {
                learned = try await songsNow(of: itemId, with: client)
            } catch {
                Logger.music.error("SCROBBLE without the songs of its title item=\(itemId, privacy: .private(mask: .hash)) reason=\(FailureReason.of(error), privacy: .public)")
            }
            if let songs = state.scrobbles.songs(of: itemId, learned: state.lists.songs[itemId] ?? learned) {
                countHeard(itemId: itemId, among: songs, in: state, with: client)
            } else {
                state.heard[itemId] = nil
            }
        }
    }

    /// Books the songs of what was heard, all in this one step and in its
    /// order. What goes out for them is not waited for: a server that hangs
    /// on one song keeps no other one back.
    private func countHeard(itemId: String, among songs: [ScrobbleTurn.Song], in state: SubsonicAccountState, with client: SubsonicClient) {
        let send = counter(by: client)
        for (currentTime, duration) in state.heard.removeValue(forKey: itemId) ?? [] {
            guard let song = ScrobbleTurn.song(at: currentTime, in: songs) else { continue }
            let run = Self.run(of: song, at: currentTime, duration: duration, among: songs)
            guard let booking = state.scrobbles.book(song, offset: run.offset, length: run.length, in: itemId) else { continue }
            Task { Self.logRefused(await state.scrobbles.send(booking, by: send)) }
        }
    }

    /// Sends one play of a song heard now; one that did not go through waits
    /// (`HeldPlays`).
    private func counter(by client: SubsonicClient) -> (String) async throws -> Void {
        let (plays, heard) = (plays, Date())
        return { song in
            try await plays.count(Self.serverId(song), for: Self.heldAccount(of: client), heard: heard) {
                try await client.scrobble(id: $0, submission: true)
            }
        }
    }

    private static func heldAccount(of client: SubsonicClient) -> String {
        HeldPlayRule.account(service: heldPlays, server: client.baseURL.absoluteString, user: client.username)
    }
    private static let heldPlays = "sub"

    /// Only a play that may have arrived asks for the last play of its song.
    /// The server put that date there by its own clock, so two minutes
    /// between the clocks still count as the same play.
    func sendHeldPlays() async {
        guard let client else { return }
        await plays.send(for: Self.heldAccount(of: client), slackMs: 120_000, asksAlways: false, last: client.lastPlay) { song, ms in
            try await client.scrobble(id: song, heardMs: ms)
        }
    }

    /// The place in the song and its length, for the rule of its run.
    private static func run(of song: ScrobbleTurn.Song, at currentTime: Double, duration: Double,
                            among songs: [ScrobbleTurn.Song]) -> (offset: Double, length: Double) {
        let next = songs.first { $0.start > song.start }?.start ?? duration
        return (max(0, currentTime - song.start), max(0, next - song.start))
    }

    /// A scrobble the server did not take is logged and asked again at the
    /// next call, not booked as done.
    private static func logRefused(_ refused: (song: String, error: Error)?) {
        guard let refused else { return }
        Logger.music.error("SCROBBLE failed song=\(refused.song, privacy: .private(mask: .hash)) reason=\(FailureReason.of(refused.error), privacy: .public)")
    }

    /// The bookmark of `itemId` in `song`. The song may have been learned
    /// before the server renamed its ids, so it is named in the form the
    /// server answers to. A place the device cannot count is no bookmark.
    private func writeBookmark(_ song: ScrobbleTurn.Song, at currentTime: Double, of itemId: String,
                               with client: SubsonicClient) async throws {
        guard let positionMs = WholeNumber.of(max(0, currentTime - song.start) * 1000) else {
            Logger.music.notice("BOOKMARK write skipped: the place is no whole number")
            return
        }
        try await client.createBookmark(songId: Self.serverId(song.id), positionMs: positionMs, comment: Self.canonicalItemId(itemId))
        Logger.music.notice("BOOKMARK write item=\(itemId, privacy: .private(mask: .hash)) song=\(song.id, privacy: .private(mask: .hash)) pos=\(positionMs)ms")
    }

    /// The songs an album or a playlist holds on the server now, asked of
    /// the client of the write. What the pages show stays as it is: a row
    /// is removed by its place in the list shown.
    private func songsNow(of itemId: String, with client: SubsonicClient) async throws -> [ScrobbleTurn.Song] {
        let songs: [SubsonicSong]
        if let albumId = Self.id(itemId, kind: "album"), let album = try await client.album(id: albumId) {
            songs = album.song ?? []
        } else if let playlistId = Self.id(itemId, kind: "playlist"), let list = try await client.playlist(id: playlistId) {
            songs = list.entry ?? []
        } else {
            throw SubsonicClient.SubsonicError.decoding
        }
        return Self.tracksAndChapters(from: songs).0.map { ($0.contentUrl, $0.startOffset ?? 0) }
    }

    /// What a failed read says about the bookmarks (`BookmarkAnswer`): an
    /// answer in the protocol, or that the address is not there, can say
    /// that the server has none; a refused sign-in says nothing about them.
    nonisolated static func bookmarkFailure(_ error: Error) -> BookmarkAnswer.Failure {
        if error.isCancellation { return .takenBack }
        switch error as? SubsonicClient.SubsonicError {
        case .api(let code, _):
            if code == 0 { return .generalError }
            return SubsonicSignIn.refusal(forCode: code) == nil ? .refused : .saysNothing
        case .http(let code):
            return code == 501 || StatusMeaning.from(status: code).isAbsence ? .refused : .saysNothing
        default: return .saysNothing
        }
    }

    /// The server's bookmarks, asked each time: a list kept for the process
    /// would hide a stand another device wrote since.
    /// What the answer says about them stands with the account it was asked
    /// for (`BookmarkAnswer`).
    private func loadBookmarks(in state: SubsonicAccountState, with client: SubsonicClient) async throws -> [SubsonicBookmark] {
        let account = Self.account(of: client)
        do {
            let bookmarks = try await client.getBookmarks()
            state.bookmarks.read()
            BookmarkAnswer.noteGiven(account)
            return bookmarks
        } catch {
            state.bookmarks.failed(Self.bookmarkFailure(error), at: bookmarkClock(), gaveThem: BookmarkAnswer.gave(account))
            throw error
        }
    }

    /// Reconstruct per-item continue progress from bookmarks: group by the
    /// item id in the comment (a playlist, an album, a Booksonic book),
    /// fetch the item's songs once so a device that never opened it can
    /// put the bookmark back on its time line, keep the most recent per
    /// item through the ONE rule `BookmarkProgressMath.resume`. A bookmark
    /// whose song is no longer in the item is cleanly dropped. `unread` are
    /// the items whose songs did not come.
    private func playlistProgress(from bookmarks: [SubsonicBookmark], in state: SubsonicAccountState,
                                  with client: SubsonicClient) async
        -> (stands: [String: BookProgress], unread: Set<String>) {
        // Read once for the whole pass: a server report landing between two
        // awaits below must not give one item two forms.
        let canonical = Self.idsAreCanonical
        var byItem: [String: [SubsonicBookmark]] = [:]
        for bm in bookmarks {
            guard let comment = bm.comment, Self.continueScope(itemId: comment) else { continue }
            // An old and a new comment for one item are one item.
            byItem[Self.canonicalItemId(comment, canonical: canonical), default: []].append(bm)
        }
        var result: [String: BookProgress] = [:]
        var unread: Set<String> = []
        for (itemId, bms) in byItem {
            // A read for the progress, not a load for playing (`songDetail`).
            let detail: LibraryItemDetail
            do {
                detail = try await songDetail(itemId: itemId, in: state, with: client)
            } catch {
                // A list the server no longer has owes no stand.
                if !SubsonicClient.saysNotThere(error) { unread.insert(itemId) }
                Logger.music.notice("BOOKMARK item not read item=\(itemId, privacy: .private(mask: .hash)) by=library reason=\(FailureReason.of(error), privacy: .public)")
                continue
            }
            guard let songs = state.lists.songs[itemId],
                  let duration = detail.media.duration, duration > 0,
                  let pick = BookmarkProgressMath.resume(bookmarks: bms, itemId: itemId,
                                                        songs: songs, stamp: Self.bookmarkStamp,
                                                        key: { Self.canonicalItemId($0, canonical: canonical) }) else { continue }
            Logger.music.notice("BOOKMARK read item=\(itemId, privacy: .private(mask: .hash)) bookmarks=\(bms.count) time=\(WholeNumber.logged(pick.time))s by=library")
            result[itemId] = BookmarkProgressMath.progress(
                currentTime: pick.time, duration: duration, lastUpdate: pick.stamp)
        }
        return (result, unread)
    }

    /// Fallback for servers without a usable bookmark API: continue progress from
    /// the per-second local position backups (written by the player) for the
    /// playlists we know. Storage TECHNIQUE mirrors `LocalProvider` (that provider
    /// stays untouched. This is a self-contained copy). `answered` is false
    /// when the playlists did not read and the last ones stood in.
    private func localPlaylistProgress(in state: SubsonicAccountState,
                                       with client: SubsonicClient) async -> (stands: [String: BookProgress], answered: Bool) {
        var answered = true
        do {
            state.playlistsSeen = try await client.playlists().map(Self.domainPlaylist)
        } catch {
            answered = false
            Logger.music.notice("SUBSONIC playlists not read for the progress, the last ones stand: \(FailureReason.of(error), privacy: .public)")
        }
        var result: [String: BookProgress] = [:]
        for pl in state.playlistsSeen {
            let itemId = Self.itemId(playlistId: pl.id)
            result[itemId] = BookmarkProgressMath.progress(fromStand: ListeningStore.backup(itemId), duration: pl.duration)
        }
        // Albums join the local fallback. Same localPosition machinery,
        // sourced from the session's album cache.
        for album in cachedAlbumItems {
            result[album.id] = BookmarkProgressMath.progress(fromStand: ListeningStore.backup(album.id),
                                                             duration: album.media?.duration)
        }
        return (result, answered)
    }

    // MARK: - Bookmarks (unsupported)

    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}

    // MARK: - Mapping helpers

    /// Map a page of albums OFF the main actor (per-album ISO8601 parsing adds
    /// up on big catalogs; the provider is MainActor by project default).
    /// `@concurrent`: runs on the cooperative pool instead of the calling
    /// MainActor (the previous inner `Task.detached` did the same job; @concurrent
    /// expresses it directly and drops the extra hop).
    @concurrent nonisolated private static func mapAlbums(_ albums: [SubsonicAlbum]) async -> [LibraryItem] {
        albums.map { libraryItem(from: $0) }
    }

    nonisolated static func libraryItem(from album: SubsonicAlbum) -> LibraryItem {
        LibraryItem(
            id: Self.itemId(albumId: album.id),
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(
                    title: album.name, authorName: album.artist, narratorName: nil,
                    seriesName: nil, genres: album.genre.map { [$0] }, publishedYear: nil,
                    description: nil
                ),
                duration: album.duration.map(Double.init),
                chapters: nil,
                tracks: nil
            ),
            addedAt: Self.parseCreated(album.created),
            // OpenSubsonic only; without it the shelf names no listen.
            lastPlayedAt: Self.parseCreated(album.played)
        )
    }

    // MARK: - Wire → domain (anti-corruption boundary; pure, tested)

    nonisolated static func domainArtist(_ wire: SubsonicArtist) -> MusicArtist {
        MusicArtist(id: wire.id, itemId: itemId(artistId: wire.id), name: wire.name, albumCount: wire.albumCount)
    }

    nonisolated static func domainPlaylist(_ wire: SubsonicPlaylist) -> MusicPlaylist {
        MusicPlaylist(
            id: wire.id, itemId: itemId(playlistId: wire.id), name: wire.name, songCount: wire.songCount,
            duration: wire.duration.map(Double.init),
            changedAt: PlaylistPresentation.changedDate(wire.changed)
                .map { $0.timeIntervalSince1970 * 1000 })
    }

    nonisolated static func domainArtistInfo(_ wire: SubsonicArtistInfo) -> MusicArtistInfo {
        MusicArtistInfo(
            biography: wire.biography,
            // The hero renders ONE image. Take the largest the server offers.
            imageURL: (wire.largeImageUrl ?? wire.mediumImageUrl ?? wire.smallImageUrl)
                .flatMap { URL(string: $0) },
            similarArtistNames: (wire.similarArtist ?? []).compactMap(\.name),
            musicBrainzId: wire.musicBrainzId)
    }

    nonisolated static func domainAlbumInfo(_ wire: SubsonicAlbumInfo) -> MusicAlbumInfo {
        MusicAlbumInfo(notes: wire.notes, musicBrainzId: wire.musicBrainzId)
    }

    /// OpenSubsonic structured lyrics → the app's `SongLyrics`; prefers a
    /// synced variant. (Moved from LyricsParser: wire knowledge belongs to
    /// the provider boundary, the UI only sees `SongLyrics`.)
    nonisolated static func songLyrics(fromStructured list: [SubsonicStructuredLyrics]) -> SongLyrics? {
        let best = list.first { $0.synced == true } ?? list.first
        guard let best, let rawLines = best.line, !rawLines.isEmpty else { return nil }
        let offset = (best.offset ?? 0) / 1000
        let synced = best.synced == true
        let lines = rawLines.map {
            LyricsLine(start: synced ? ($0.start.map { max(0, $0 / 1000 + offset) }) : nil,
                       text: $0.value)
        }
        return SongLyrics(synced: synced, lines: lines)
    }

    nonisolated static func itemId(albumId: String) -> String { "sub:album:\(albumId)" }
    nonisolated static func itemId(playlistId: String) -> String { "sub:playlist:\(playlistId)" }
    nonisolated static func itemId(songId: String) -> String { "sub:song:\(songId)" }
    nonisolated static func itemId(artistId: String) -> String { "sub:artist:\(artistId)" }

    /// Whether this item id belongs to the Subsonic music namespace. Gates the
    /// music-only "Add to Playlist" action (albums/songs/playlists are `sub:…`).
    nonisolated static func owns(itemId: String) -> Bool { itemId.hasPrefix("sub:") }

    /// Extracts the raw id for a given kind ("album"/"playlist") from `sub:<kind>:<id>`,
    /// in the form the server answers to (`serverId`).
    nonisolated static func id(_ itemId: String, kind: String, canonical: Bool = idsAreCanonical) -> String? {
        guard let parts = subParts(itemId), parts.kind == kind else { return nil }
        return serverId(parts.raw, canonical: canonical)
    }

    /// The one reading of a `sub:` item id: its kind and its raw part, the
    /// raw part whole even when it holds a colon. Nil for any other id and
    /// for an empty raw part: `sub:playlist:` names nothing, on every way.
    nonisolated static func subParts(_ itemId: String) -> (kind: String, raw: String)? {
        guard itemId.hasPrefix("sub:") else { return nil }
        let parts = itemId.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[2].isEmpty else { return nil }
        return (String(parts[1]), String(parts[2]))
    }

    /// The bare id after `sub:<kind>:` regardless of kind (for cover art),
    /// in the form the server answers to.
    nonisolated private static func rawId(_ itemId: String, canonical: Bool = idsAreCanonical) -> String? {
        subParts(itemId).map { serverId($0.raw, canonical: canonical) }
    }

    /// The door every stored id passes on its way to the server. Navidrome
    /// 0.64 recomputes every id it hands out (songs, albums, artists,
    /// playlists and the rest) from the old one, and answers an old one with
    /// error 70; a store written before the
    /// update keeps the old ones. On a new id the rule is the identity, so
    /// passing through it twice changes nothing.
    nonisolated static func serverId(_ raw: String, canonical: Bool = idsAreCanonical) -> String {
        canonical ? NavidromeID.canonical(raw) : raw
    }

    /// A `sub:` item id with its raw part in the form the server answers to;
    /// any other id unchanged. Where an id is compared rather than sent (a
    /// bookmark's comment), both sides take this form.
    nonisolated static func canonicalItemId(_ itemId: String, canonical: Bool = idsAreCanonical) -> String {
        guard let parts = subParts(itemId) else { return itemId }
        return "sub:\(parts.kind):\(serverId(parts.raw, canonical: canonical))"
    }

    /// Whether the server set up here is a Navidrome with the new ids, by
    /// the type and version it last reported about itself.
    nonisolated static var idsAreCanonical: Bool {
        guard let server = configuredServerKey else { return false }
        return NavidromeIDRule.applies(type: SubsonicClient.reportedType(server: server),
                                       version: SubsonicClient.reportedVersion(server: server))
    }

    /// Whether rounds that carry the music server's ids may run: no server
    /// set up here (nothing to answer to), or the rule of `idsAreCanonical`
    /// is decided (type, and for Navidrome the version), or the wait is
    /// over (`NavidromeIDRule.formSettled`: a request ended without
    /// teaching the form, or `idFormWaitLimit` seconds passed). Right after
    /// a new address and before its first answer the rule reads "old ids"
    /// whatever the server is; once the wait is over the form stands as it is.
    nonisolated static func idFormSettled(now: Double = Date().timeIntervalSince1970) -> Bool {
        guard let server = configuredServerKey else { return true }
        let decided = NavidromeIDRule.isDecided(type: SubsonicClient.reportedType(server: server),
                                                version: SubsonicClient.reportedVersion(server: server))
        if decided { return true }
        let wait = SubsonicClient.formWait(server: server, now: now)
        return NavidromeIDRule.formSettled(decided: false, attemptEnded: wait.attemptEnded,
                                           waited: wait.waited, limit: idFormWaitLimit)
    }

    /// How long rounds wait at most for a new address to name its form.
    /// Chosen, not measured: long enough for the first answer of a slow
    /// server, short enough that a family never waits for long.
    nonisolated static let idFormWaitLimit: Double = 120

    /// The key of the server set up here (host, a port that is not its
    /// scheme's default, and path: `SubsonicClient.serverKey`), or nil without one
    /// the client could take.
    nonisolated static var configuredServerKey: String? {
        storedServerAddress.map(SubsonicClient.serverKey(for:))
    }

    /// ISO-8601 `created` → epoch ms (matches ABS `addedAt`), for "Recently Added".
    /// Navidrome sends fractional seconds; `ServerTimestamp` reads both forms.
    nonisolated private static func parseCreated(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        return ServerTimestamp.milliseconds(raw)
    }
}

// MARK: - Global search (SearchableProvider)

extension SubsonicProvider {
    /// Artists seen through search. The artist route needs the domain value.
    func artist(forId id: String) -> MusicArtist? {
        state.searchedArtistsById[id]
    }

    /// Cache a browsed artist so the shared artist route resolves it (same
    /// path as a server search hit).
    func cacheSearchedArtist(_ artist: MusicArtist) {
        state.searchedArtistsById[artist.id] = artist
    }

    /// The album items this session has cached (offline browse deck).
    var cachedAlbumItems: [LibraryItem] {
        itemsById.values.filter { Self.id($0.id, kind: "album") != nil }
    }

    // MARK: MusicProvider id namespace (instance shape over the statics)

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

extension SubsonicProvider: SearchableProvider {
    @MainActor
    func search(query: String) async throws -> [SearchResult] {
        #if DEBUG
        if UITestSeed.isActive {
            // Seeded stock, no server. Albums/songs from the item cache plus
            // the seeded playlists through the SAME local name filter, so the
            // journey can assert all four music sections.
            return offlineSearch(query) + UITestSeed.seedPlaylists
                .filter { PodcastLocalSearch.matches($0.name ?? "", query) }
                .map { list in
                    SearchResult(id: Self.itemId(playlistId: list.id), kind: .playlist,
                                 title: list.name ?? "")
                }
        }
        #endif
        let state = self.state
        guard let client, await Reachability.isConnected() else { return offlineSearch(query) }
        let server = Self.coverMemoServer
        let hits = try await client.search3(query: query,
                                           musicFolderIds: folderScope(for: .music))
        var out: [SearchResult] = []
        learnCovers(hits.song ?? [], askedOf: server)
        for artist in hits.artist ?? [] {
            guard let name = artist.name else { continue }
            state.searchedArtistsById[artist.id] = Self.domainArtist(artist)
            out.append(SearchResult(
                id: "sub:artist:\(artist.id)", kind: .artist, title: name,
                coverURL: coverURL(forItemId: "sub:artist:\(artist.id)")))
        }
        for album in hits.album ?? [] {
            let item = Self.libraryItem(from: album)
            state.itemsById[item.id] = item   // resolvable for the album route + play
            out.append(SearchResult(
                id: item.id, kind: .album, title: item.title,
                subtitle: album.artist, coverURL: coverURL(forItemId: item.id)))
        }
        for song in hits.song ?? [] {
            guard let title = song.title else { continue }
            let id = "sub:song:\(song.id)"
            // Minimal item so a tap-to-play resolves; open() fetches the detail.
            if state.itemsById[id] == nil {
                state.itemsById[id] = LibraryItem(
                    id: id,
                    media: LibraryItemMedia(
                        metadata: LibraryItemMetadata(
                            title: title, authorName: song.artist, narratorName: nil,
                            seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                        duration: nil, chapters: nil, tracks: nil),
                    addedAt: nil)
            }
            out.append(SearchResult(
                id: id, kind: .song, title: title, subtitle: song.artist,
                coverURL: coverURL(forItemId: id)))
        }
        // Search3 ships NO playlists. Filter the (junk-cleaned) playlist
        // list LOCALLY over the same match rule the podcast search uses.
        // Honest limit: this is a client-side name filter, not a server hit.
        let known = await IndexRunLine.measured("searchPlaylists", id: providerId) { try await allPlaylists() }
        let lists = PlaylistPresentation.realPlaylists(known ?? [])
            .filter { PodcastLocalSearch.matches($0.name ?? "", query) }
        for list in lists {
            let pid = Self.itemId(playlistId: list.id)
            if state.itemsById[pid] == nil {
                state.itemsById[pid] = LibraryItem(
                    id: pid,
                    media: LibraryItemMedia(
                        metadata: LibraryItemMetadata(
                            title: list.name, authorName: nil, narratorName: nil,
                            seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                        duration: list.duration, chapters: nil, tracks: nil),
                    addedAt: nil)
            }
            out.append(SearchResult(
                id: pid, kind: .playlist, title: list.name ?? "",
                coverURL: coverURL(forItemId: pid)))
        }
        return out
    }

    /// Offline: the cached album/song stock this session has seen; playable
    /// only when downloaded.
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

extension SubsonicProvider: AlbumFavourites {
    var albumFavouriteSet: Set<String>? {
        get { state.lists.starredAlbums }
        set { state.lists.starredAlbums = newValue }
    }
    var albumFavouriteLogName: String { "SUBSONIC starred" }
    func albumFavouriteId(of itemId: String) -> String? { Self.id(itemId, kind: "album") }
    func fetchAlbumFavourites() async throws -> Set<String>? {
        guard let client else { return nil }
        return Set(try await client.starredAlbums(musicFolderIds: folderScope(for: .music)).map(\.id))
    }
    func sendAlbumFavourite(albumId: String, on: Bool) async throws {
        guard let client else { throw albumFavouriteUnavailable }
        try await client.star(id: albumId, starred: on)
    }
    var albumFavouriteUnavailable: Error { SubsonicClient.SubsonicError.network }
}
