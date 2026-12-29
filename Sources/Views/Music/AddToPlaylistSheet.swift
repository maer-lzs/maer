// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import Combine
import OSLog

/// THE playlist flow. One entry point, one sheet, one create dialog, for
/// both worlds. The worlds differ, a server playlist can only hold what the
/// server owns, and that is a stated choice in ONE place, not a property of
/// the surface that was long-pressed.
///
/// A button inside a `contextMenu` or a swipe action can only flip a state:
/// the presentation must hang OUTSIDE it, because the menu's hierarchy is
/// torn down when it closes and a sheet attached there is never presented.
/// So the button only asks, this type holds the state, and `RootView`
/// presents. Creating from inside the sheet PUSHES (no sheet over sheet).
@MainActor
final class PlaylistPresenter: ObservableObject {
    static let shared = PlaylistPresenter()
    /// A test builds one of its own.
    init() {}

    /// The device lists, for adding and creating.
    private var lists: MaerPlaylists { .shared }

    /// Entries looking for a home. The titles travel WITH the ids: the
    /// surface had the name on screen at the moment of the tap, the resolving
    /// routine may not (cold catalogue cache).
    struct AddRequest: Identifiable {
        let ids: [String]
        let titles: [String: String]
        var id: String { ids.joined(separator: "|") }
    }

    /// A new list, optionally with entries to put into it right away.
    struct CreateRequest: Identifiable {
        var place: PlaylistPlace
        /// What may be chosen. One place means no choice is shown.
        var places: [PlaylistPlace]
        /// The servers a server list may be made on: one for entries of one
        /// server, every active one for an empty list (then the form asks
        /// "Where?" per server).
        var servers: [MusicSourceRule.Server] = []
        var ids: [String] = []
        var titles: [String: String] = [:]
        let id = UUID()
    }

    @Published var adding: AddRequest?
    @Published var creating: CreateRequest?
    @Published var message: String?
    /// A followed show whose rule just went into a list, while its
    /// downloads are off (`RoutinePlayback.autoDownloadOffer`).
    @Published var offeringAutoDownload: PodcastShow?
    /// The direction the offer sets with it (`RoutinePlayback.offerDirection`).
    var offeringDirection: PodcastAutoDownload.Direction?

    /// WHICH hierarchy has to present. A sheet cannot be presented from the
    /// root while another sheet is already up, so a surface living inside one
    /// (the queue, the player) carries its own presentation host and stamps
    /// its requests with it. The root host then stays out of the way. The
    /// stamp travels through the environment, so no call site has to know
    /// where it is being shown.
    @Published private(set) var host: UUID = PlaylistHostID.root

    /// How far a long add came before a part of it failed (`PartlyAdded`):
    /// the next add of the same songs to the same list sends the rest alone,
    /// in the same sheet or from the title again (a list just made closes
    /// its form).
    private var partlyAdded: (playlist: String, songIds: [String], landed: Int)?

    func askToAdd(_ ids: [String], titles: [String: String] = [:],
                  host: UUID = PlaylistHostID.root) {
        self.host = host
        adding = AddRequest(ids: ids, titles: titles)
    }

    /// The one create entry. `place` is what the calling surface means (the
    /// row card of that world); the choice stays visible so it can be changed.
    func askToCreate(place: PlaylistPlace = .device,
                     ids: [String] = [], titles: [String: String] = [:],
                     host: UUID = PlaylistHostID.root) {
        self.host = host
        let places = Self.places(for: ids)
        creating = CreateRequest(place: places.contains(place) ? place : .device,
                                 places: places, servers: Self.servers(for: ids), ids: ids, titles: titles)
    }

    /// Which worlds these entries may go to. With nothing selected (creating
    /// an empty list) both stand, as far as a server exists at all.
    static func places(for ids: [String]) -> [PlaylistPlace] {
        PlaylistDestination.places(servers: servers(for: ids))
    }

    /// The servers these entries may be filed on: each entry's server by
    /// its namespace, never the device's choice (`PlaylistDestination`).
    static func servers(for ids: [String]) -> [MusicSourceRule.Server] {
        PlaylistDestination.servers(active: AppSession.shared.activeMusicServers,
                                    owners: ids.map(MusicSourceRule.owner))
    }

    /// Entries of two servers at once, for the sentence in the sheet.
    static func mixesServers(_ ids: [String]) -> Bool {
        PlaylistDestination.mixesServers(ids.map(MusicSourceRule.owner))
    }

    // MARK: - Doing it

    /// False when songs of a title did not come: then nothing is added, as on
    /// a server's list, because an album is no entry of a list.
    /// `server` answers for an id in place of its own source, `store` holds
    /// the lists; a test hands both in.
    @discardableResult
    func addToDevice(_ ids: [String], titles: [String: String], listId: String, listName: String,
                     server: ((String) -> any MusicProvider)? = nil, store: MaerPlaylists? = nil,
                     stored: CollectionSongs.Stored = { CollectionSongs.downloaded($0) }) async -> Bool {
        let expanded = await Self.expandedForDevice(ids, titles: titles, server: server, stored: stored)
        guard expanded.unloaded == 0 else {
            Logger.library.error("PLAYLIST device add held: \(expanded.unloaded) of \(ids.count) titles gave no songs")
            message = String(localized: "Adding to the playlist did not fully work. Try again.")
            return false
        }
        guard !expanded.ids.isEmpty else {
            message = String(localized: "Nothing to add.")
            return true
        }
        let outcome = (store ?? lists).add(itemIds: expanded.ids, to: listId, knownTitles: expanded.titles)
        // Every outcome is said as it is: a bulk that added nothing says
        // why, as one title does.
        message = Self.text(for: outcome, listName: listName)
        offeringDirection = RoutinePlayback.offerDirection(for: expanded.ids)
        if outcome == .added { offeringAutoDownload = RoutinePlayback.autoDownloadOffer(for: expanded.ids) }
        return true
    }

    /// The songs of the titles in their order, and how many titles gave none.
    static func songs(of ids: [String], load: (String) async -> [String]) async -> (songIds: [String], unloaded: Int) {
        var songIds: [String] = []
        var unloaded = 0
        for id in ids {
            let found = await load(id)
            if found.isEmpty { unloaded += 1 }
            songIds.append(contentsOf: found)
        }
        return (songIds, unloaded)
    }

    /// The server states which songs an item contributes. An album expands
    /// there exactly as it does here.
    /// `account` is the one the playlist belongs to, nil for the one signed
    /// in now. Its id names nothing, or another list, at the next account,
    /// so it is asked right before the write.
    /// `server` is the server a test hands in for the playlist's own.
    func addToServer(_ ids: [String], playlistItemId: String, of account: MusicAccountSwitch.Account? = nil,
                     on server: (any MusicProvider)? = nil) async -> Bool {
        let account = account ?? MusicAccountSwitch.stored(for: playlistItemId)
        // The TARGET decides, not the device: the songs are written into
        // THIS playlist's server, and expanding an album against another
        // one would answer with nothing.
        let music = server ?? AppSession.shared.musicProvider(for: playlistItemId)
        // Songs that did not come are no songs that are not there.
        let note = MusicSongsFailure.Note()
        let (songIds, unloaded) = await MusicSongsFailure.$note.withValue(note) {
            await Self.songs(of: ids) { await music.songIds(forItemId: $0) }
        }
        var landed = partlyAdded.flatMap { $0.playlist == playlistItemId && $0.songIds == songIds ? $0.landed : nil } ?? 0
        if landed > 0 {
            // What landed counts while it still ends the list: a person may
            // have changed the list since. The part that failed may have
            // landed too, with its answer lost, so the longest beginning
            // that ends the list counts.
            let held = await MusicSongsFailure.$note.withValue(note) { await music.songIds(forItemId: playlistItemId) }
            landed = (landed...songIds.count).last { held.suffix($0).elementsEqual(songIds.prefix($0)) } ?? 0
        }
        guard !note.failed else {
            message = String(localized: "Adding to the playlist did not fully work. Try again.")
            return false
        }
        guard !songIds.isEmpty else {
            message = String(localized: "Nothing to add.")
            return false
        }
        // A title whose songs could not be loaded is not left out in
        // silence: nothing is added, and the sheet says so, as for a failed add.
        guard unloaded == 0 else {
            Logger.library.error("PLAYLIST server add held: \(unloaded) of \(ids.count) titles gave no songs")
            message = String(localized: "Adding to the playlist did not fully work. Try again.")
            return false
        }
        guard !MusicAccountSwitch.isLeft(account, now: MusicAccountSwitch.stored(for: playlistItemId)) else {
            Logger.library.notice("PLAYLIST server add held: the account changed on the way")
            message = String(localized: "Adding to the playlist did not fully work. Try again.")
            return false
        }
        do {
            try await music.addSongs(Array(songIds.dropFirst(landed)), toPlaylistItemId: playlistItemId)
            partlyAdded = nil
            music.librarySynced.send()
            return true
        } catch {
            if let partly = error as? PartlyAdded {
                partlyAdded = (playlistItemId, songIds, landed + partly.landed)
                music.librarySynced.send()
            }
            Logger.library.error("PLAYLIST server add failed reason=\(FailureReason.of(error), privacy: .public)")
            message = String(localized: "Adding to the playlist did not fully work. Try again.")
            return false
        }
    }

    /// What the sheet does once the playlist was created: whether it
    /// closes, and the sentence the place that showed it says.
    /// The playlist stands either way, so the sheet always closes: open, a
    /// second tap made a second list of the same name.
    nonisolated static func afterCreate(added: Bool) -> (closes: Bool, sentence: String?) {
        (true, added ? nil : String(localized: "Playlist created, but the title was not added."))
    }

    /// `make`, and what asked for the list goes once it stands: the create
    /// dialog, or the add sheet with the form pushed inside it. Left open, a
    /// tap on the new list there added the same titles a second time.
    func create(name: String, place: PlaylistPlace, server: MusicSourceRule.Server?,
                ids: [String], titles: [String: String], answering: (any MusicProvider)? = nil) async -> Bool {
        // A sheet pulled down while the server works may be followed by
        // another one, which the late answer leaves standing.
        let asked = (adding: adding?.id, creating: creating?.id)
        let done = await make(name: name, place: place, server: server, ids: ids, titles: titles, answering: answering)
        if done {
            if adding?.id == asked.adding { adding = nil }
            if creating?.id == asked.creating { creating = nil }
        }
        return done
    }

    /// Create in the chosen world and put the carried entries in. Returns
    /// false when the playlist could not be created; the caller then keeps
    /// the form open. Once it stands, the form closes (`afterCreate`).
    /// `answering` is the server a test hands in for the chosen one.
    private func make(name rawName: String, place: PlaylistPlace, server: MusicSourceRule.Server?,
                      ids: [String], titles: [String: String], answering: (any MusicProvider)? = nil) async -> Bool {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? String(localized: "Playlist") : trimmed
        switch place {
        case .device:
            let list = lists.create(name: name)
            guard !ids.isEmpty else { return true }
            let after = Self.afterCreate(added: await addToDevice(ids, titles: titles, listId: list.id, listName: name))
            if let sentence = after.sentence { message = sentence }
            return after.closes
        case .server:
            // The chosen server, never "the music provider": with two
            // servers that is the union, which has no one place to create in.
            // With one it is the same provider as before.
            guard let server else {
                message = String(localized: "Could not create the playlist.")
                return false
            }
            let music = answering ?? AppSession.shared.musicProvider(serving: .one(server))
            let account = MusicAccountSwitch.stored(at: server)
            let created = await FetchAnswer.of("playlist create", logger: .library) { try await music.createPlaylist(name: name) }
            guard case .value(let named) = created else {
                message = String(localized: "Could not create the playlist.")
                return false
            }
            // The row is server truth. Without this the new list appears
            // only after the next sync.
            music.librarySynced.send()
            guard !ids.isEmpty else { return true }
            // An unnamed list is looked for by its name; an account that
            // changed meanwhile is refused by the add below, not here.
            var playlistItemId = named
            if playlistItemId == nil { playlistItemId = await Self.unnamedList(name, on: music) }
            var added = false
            if let playlistItemId { added = await addToServer(ids, playlistItemId: playlistItemId, of: account, on: answering) }
            let after = Self.afterCreate(added: added)
            // The add's own sentence gives way to the one that says the
            // playlist stands.
            if let sentence = after.sentence { message = sentence }
            return after.closes
        }
    }

    /// The list just made on a server that took the create without naming it
    /// (older ones do): the only one of that name, or the one changed last.
    /// Nil when several of the name stand and no moment tells them apart:
    /// titles never land in a list the person did not mean.
    private static func unnamedList(_ name: String, on music: any MusicProvider) async -> String? {
        let lists = await FetchAnswer.of("created playlist", logger: .library) { try await music.allPlaylists() }
        let namesakes = (lists.value ?? []).filter { $0.name == name }.sorted { ($0.changedAt ?? 0) > ($1.changedAt ?? 0) }
        guard let first = namesakes.first else { return nil }
        guard namesakes.count == 1 || (first.changedAt ?? 0) > (namesakes[1].changedAt ?? 0) else { return nil }
        return first.itemId
    }

    // MARK: - Expansion (device world)

    /// Playlists are SONGS, not albums: a container lands as its tracks, a
    /// WORK (reading, radio play) stays ONE entry.
    /// `PlaylistDestination.expansion` decides; this routine only fetches
    /// what the decision asks for.
    ///
    /// The catalogue provider grew out of the AUDIOBOOK path, where one id IS
    /// the whole work. The playlist add inherited that assumption and asked
    /// the form switch only for catalogue ids, never for a server album.
    ///
    /// `unloaded` counts the containers whose songs did not come. They
    /// contribute nothing: taken in as one entry, an album stood in the list
    /// as if it were a song.
    /// `router` answers for the detail of a catalogue release.
    static func expandedForDevice(_ ids: [String], titles carried: [String: String] = [:],
                                  server: ((String) -> any MusicProvider)? = nil, router: ItemRouter = .live,
                                  stored: CollectionSongs.Stored = { CollectionSongs.downloaded($0) })
        async -> (ids: [String], titles: [String: String], unloaded: Int) {
        var out: [String] = []
        var titles = carried
        var unloaded = 0
        for id in ids {
            // The id carries its source; the device's choice does not.
            let music = server?(id) ?? AppSession.shared.musicProvider(for: id)
            let kind = music.owns(itemId: id) ? music.kind(of: id) : nil
            switch PlaylistDestination.expansion(for: id, serverKind: kind) {
            case .asIs:
                out.append(id)
            case .serverContainer:
                let pool = await CollectionSongs.serverPool(id, from: music, stored: stored)
                if case .unavailable = pool { unloaded += 1 }
                for song in pool.items {
                    out.append(song.id)
                    if let title = MaerPlaylists.usableTitle(song.title, for: song.id) {
                        titles[song.id] = title
                    }
                }
            case .catalogRelease:
                let expanded = await expandedCatalogRelease(id, router: router)
                if !expanded.loaded { unloaded += 1 }
                out.append(contentsOf: expanded.ids)
                titles.merge(expanded.titles) { old, _ in old }
            }
        }
        return (out, titles, unloaded)
    }

    /// The catalogue's album/work switch. A release only expands when the
    /// form says "album" AND it really carries several tracks.
    /// The detail is asked of `router`, the form of `archiveForm` (the
    /// catalogue's register, which that detail fills); both are the live ones
    /// by default, a witness hands in its own. Without an answer the detail
    /// `stored` with a download says it, so a downloaded work goes in
    /// offline. A release with neither gives nothing and says so (`loaded`).
    static func expandedCatalogRelease(_ id: String, router: ItemRouter = .live,
                                       archiveForm: (String) -> ArchiveItemForm? = {
                                           FreeCatalogProvider.shared.archiveForm(itemId: $0)
                                       },
                                       stored: (String) -> LibraryItemDetail? = {
                                           DownloadManager.shared.loadCachedDetail(forItemId: $0)
                                       }) async -> (ids: [String], titles: [String: String], loaded: Bool) {
        let form = archiveForm(id)
        guard form == nil || form == .album else { return ([id], [:], true) }
        // The form is only known once the detail was seen. Ask for it
        // rather than guessing from the id.
        let answer = await FetchAnswer.of("release for a playlist", logger: .library) {
            try await router.provider(id).fetchItemDetail(itemId: id)
        }
        guard let detail = answer.value ?? stored(id) else { return ([], [:], false) }
        guard form ?? archiveForm(id) == .album, let tracks = detail.media.tracks, tracks.count > 1 else {
            return ([id], [:], true)
        }
        var ids: [String] = []
        var titles: [String: String] = [:]
        for index in tracks.indices {
            let songId = CatalogSongID.make(album: id, index: index)
            ids.append(songId)
            if let stated = tracks[index].metadata?.title, !stated.isEmpty {
                titles[songId] = stated
            }
        }
        return (ids, titles, true)
    }

    /// Every outcome gets a sentence. Including "was already in
    /// there" and above all the limit, which is reported instead of truncating
    /// silently.
    static func text(for outcome: MaerPlaylists.AddOutcome, listName: String) -> String? {
        switch outcome {
        case .added:         return nil
        case .alreadyThere:  return String(localized: "Already in “\(listName)”.")
        case .limitReached(let limit):
            // The limit is Mär's own and the same on every way between the
            // devices (`MaerPlaylists.entryLimit`), so no way is named.
            return String(localized: "Your playlists are full (\(limit) entries). Remove something first.")
        case .notQueueable:  return String(localized: "This cannot be added to a playlist.")
        // The title could go in; the list is what is missing.
        case .listGone:      return String(localized: "“\(listName)” no longer exists.")
        case .showHasRule:   return String(localized: "“\(listName)” already has a rule for this show. Remove it first to choose another.")
        }
    }
}

// MARK: - Presentation host

/// The id of the hierarchy a playlist surface is shown in.
nonisolated enum PlaylistHostID {
    /// The app root. Everything that is not inside a modal.
    static let root = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
}

private struct PlaylistHostKey: EnvironmentKey {
    static let defaultValue = PlaylistHostID.root
}

extension EnvironmentValues {
    /// Which `playlistDialogs()` host the surrounding views belong to.
    var playlistHost: UUID {
        get { self[PlaylistHostKey.self] }
        set { self[PlaylistHostKey.self] = newValue }
    }
}

// MARK: - The one action

/// THE playlist action on every song, episode, book and catalogue row. It
/// only asks. The sheet decides which worlds are open to these entries.
struct AddToPlaylistButton: View {
    let itemId: String
    /// Several ids (an album, the queue). The same action with a set.
    var itemIds: [String]?
    /// What the calling surface has ON SCREEN for these ids.
    var knownTitles: [String: String] = [:]
    /// A surface that only learns its entry asynchronously (an album track
    /// row has to ask the server which song sits at that index) hands a
    /// resolver instead of ids. `itemId` then only serves the gate. Without
    /// this those rows would need their own copy of the action.
    var resolve: (() async -> (ids: [String], titles: [String: String]))?
    /// A routine's rule names itself (`RoutineWords`); every other entry is
    /// added to a playlist.
    var label: String?

    @Environment(\.playlistHost) private var host

    private var ids: [String] { itemIds ?? [itemId] }

    var body: some View {
        // Radio has no list entry. An endless stream is not one.
        if PlayQueue.canEnqueue(itemId) {
            Button {
                let presenter = PlaylistPresenter.shared
                guard let resolve else {
                    presenter.askToAdd(ids, titles: knownTitles, host: host)
                    return
                }
                Task {
                    let resolved = await resolve()
                    guard !resolved.ids.isEmpty else { return }
                    presenter.askToAdd(resolved.ids, titles: resolved.titles, host: host)
                }
            } label: {
                if let label {
                    Label(label, systemImage: "text.badge.plus")
                } else {
                    Label("Add to Playlist", systemImage: "text.badge.plus")
                }
            }
            .accessibilityIdentifier(label == nil ? "add-to-playlist" : "add-rule-\(itemId)")
        }
    }
}

extension View {
    /// One presentation host for the playlist surfaces. Belongs at the app
    /// root, and additionally at the root of every MODAL that carries playlist
    /// actions of its own. A sheet cannot be presented from underneath an
    /// open one, so each such hierarchy gets its own host and only the host a
    /// request came from presents it.
    func playlistDialogs(id: UUID = PlaylistHostID.root) -> some View {
        modifier(PlaylistDialogs(hostId: id))
    }
}

private struct PlaylistDialogs: ViewModifier {
    let hostId: UUID
    @ObservedObject private var presenter = PlaylistPresenter.shared

    /// nil for every host but the one that was asked. `sheet(item:)` then
    /// keeps quiet instead of racing the other host for the same request.
    private func mine<T>(_ value: T?) -> T? { presenter.host == hostId ? value : nil }

    func body(content: Content) -> some View {
        content
            .environment(\.playlistHost, hostId)
            .sheet(item: Binding(get: { mine(presenter.adding) },
                                 set: { if $0 == nil { presenter.adding = nil } })) {
                AddToPlaylistSheet(request: $0)
                    .followsAppearanceChoice()
            }
            .sheet(item: Binding(get: { mine(presenter.creating) },
                                 set: { if $0 == nil { presenter.creating = nil } })) { request in
                NavigationStack { PlaylistCreateForm(request: request) }
                    .softTopScrollEdge()
                    .followsAppearanceChoice()
            }
            // An alert presents fine from any level, so the message needs no
            // host. But it must be shown EXACTLY once.
            .alert("Playlist", isPresented: Binding(
                get: { presenter.message != nil && presenter.host == hostId },
                set: { if !$0 { presenter.message = nil } })) {
                Button("OK", role: .cancel) { presenter.message = nil }
            } message: {
                if let message = presenter.message { Text(verbatim: message) }
            }
            // Asked once after a rule went in; never switched on unasked.
            .alert("Download automatically?", isPresented: Binding(
                get: { presenter.offeringAutoDownload != nil && presenter.host == hostId },
                set: { if !$0 { presenter.offeringAutoDownload = nil } }),
                   presenting: presenter.offeringAutoDownload) { show in
                Button("Download Automatically") {
                    PodcastAutoDownload.setEnabled(show.id, true)
                    // After a rule "next" the show downloads in order, so it fetches what the rule plays.
                    if let direction = presenter.offeringDirection { PodcastAutoDownload.setDirection(show.id, direction) }
                }
                Button("Not Now", role: .cancel) {}
            } message: { show in
                Text("Offline, a routine plays only downloaded episodes. Download new episodes of “\(show.title)” automatically?")
            }
    }
}

// MARK: - The one sheet

/// Pick a list. From BOTH worlds, in one leaf. The server section only
/// appears when a server exists AND owns every selected entry: a catalogue
/// track has no address there, so the section would be a dead target.
struct AddToPlaylistSheet: View {
    let request: PlaylistPresenter.AddRequest

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var devicePlaylists = MaerPlaylists.shared
    @State private var serverPlaylists: [MusicPlaylist] = []
    @State private var loadingServer = true
    /// The server's lists could not be fetched: not "no playlists yet".
    @State private var serverFailed = false
    @State private var busy = false

    private var places: [PlaylistPlace] { PlaylistPresenter.places(for: request.ids) }
    /// The one server these entries may go to; with entries there is at
    /// most one (`PlaylistDestination.servers`).
    private var server: MusicSourceRule.Server? { PlaylistPresenter.servers(for: request.ids).first }
    private var showsServer: Bool { places.contains(.server) && server != nil }

    /// The server the sentences name: the entries' own, else the one active
    /// music server; with two and none of their own, none.
    private var namedServer: String? {
        let active = PlaylistPresenter.servers(for: [])
        let which = server ?? (active.count == 1 ? active.first : nil)
        let type = SubsonicProvider.configuredServerKey.flatMap { SubsonicClient.reportedType(server: $0) }
        return MusicSourceName.product(which, reportedType: type)
    }

    private var mixSentence: String {
        if let name = namedServer {
            return String(localized: "Mär playlists stay on your devices and can mix everything: music from \(name), open catalogs and local files.")
        }
        return String(localized: "Mär playlists stay on your devices and can mix everything: music from your music server, open catalogs and local files.")
    }

    private var onlyMaerSentence: String {
        PlaylistOnlyMaerSentence.text(namedServer: namedServer,
                                      anyMusicServer: !PlaylistPresenter.servers(for: []).isEmpty)
    }

    var body: some View {
        NavigationStack {
            List {
                if showsServer {
                    Section {
                        if loadingServer {
                            WorkingLine("Loading…")
                        } else if serverFailed {
                            LoadFailedView(form: .row, sentence: "Playlists could not be loaded.") {
                                Task { await loadServer() }
                            }
                        } else if serverPlaylists.isEmpty {
                            Text("No playlists yet.").foregroundStyle(.secondary)
                        } else {
                            ForEach(serverPlaylists) { playlist in
                                row(title: playlist.name ?? String(localized: "Playlist"),
                                    count: playlist.songCount) {
                                    if await PlaylistPresenter.shared
                                        .addToServer(request.ids, playlistItemId: playlist.itemId) { dismiss() }
                                }
                            }
                        }
                        newListLink(place: .server)
                    } header: {
                        // With two servers the section says whose lists these are.
                        if let name = request.ids.first.flatMap(AppSession.shared.musicSourceLabel(forItemId:)) {
                            Text("Server playlists") + Text(verbatim: " · \(name)")
                        } else {
                            Text("Server playlists")
                        }
                    }
                }

                // A folder holds shows only; it takes a show from the show's
                // page, never a title here.
                let lists = devicePlaylists.playlists.filter { !PodcastFolder.isFolder($0.itemIds) }
                Section {
                    if lists.isEmpty {
                        Text("No playlists yet.").foregroundStyle(.secondary)
                    } else {
                        ForEach(lists) { list in
                            row(title: list.name, count: list.itemIds.count) {
                                await PlaylistPresenter.shared
                                    .addToDevice(request.ids, titles: request.titles,
                                                 listId: list.id, listName: list.name)
                                dismiss()
                            }
                        }
                    }
                    newListLink(place: .device)
                } header: {
                    Text("Mär playlists")
                } footer: {
                    // The explanation lands where the decision is made. And
                    // it says WHY the other world may be missing instead of
                    // leaving a silent gap.
                    Text(showsServer ? mixSentence
                         : PlaylistPresenter.mixesServers(request.ids)
                         ? String(localized: "Titles from two servers only fit into a playlist on your devices: a server playlist holds its own server's music only.")
                         : onlyMaerSentence)
                }
            }
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(busy)
                        .accessibilityIdentifier("playlist-dialog-cancel")
                }
            }
            .overlay { if busy { ProgressView().controlSize(.large) } }
            .task { await loadServer() }
        }
        .softTopScrollEdge()
    }

    /// Creating from inside the sheet PUSHES. A second sheet on top of this
    /// one would not present.
    private func newListLink(place: PlaylistPlace) -> some View {
        NavigationLink {
            PlaylistCreateForm(request: .init(place: place, places: places,
                                              servers: server.map { [$0] } ?? [],
                                              ids: request.ids, titles: request.titles))
        } label: {
            Label("New Playlist", systemImage: "plus")
        }
        .disabled(busy)
    }

    private func row(title: String, count: Int?, action: @escaping () async -> Void) -> some View {
        Button {
            Task {
                busy = true
                await action()
                busy = false
            }
        } label: {
            HStack {
                Text(verbatim: title)
                Spacer()
                if let count { Text(verbatim: "\(count)").foregroundStyle(.secondary) }
            }
        }
        .disabled(busy)
    }

    private func loadServer() async {
        guard showsServer, let server else { loadingServer = false; return }
        // Only the target server's lists: with two servers the union would
        // offer the other's too, and adding there finds no songs.
        let provider = AppSession.shared.musicProvider(serving: .one(server))
        switch await FetchAnswer.of("server playlists", logger: .music, { try await provider.allPlaylists() }) {
        case .value(let all):
            serverPlaylists = PlaylistPresentation.realPlaylists(all)
            serverFailed = false
        case .failed:
            serverFailed = serverPlaylists.isEmpty
        case .cancelled:
            break
        }
        loadingServer = false
    }
}

// MARK: - The one create dialog

/// Name plus the place. With one explaining line per place, because the
/// difference between the worlds is real and only matters at this moment.
/// Used pushed (from the sheet) and presented (from the row cards).
struct PlaylistCreateForm: View {
    let request: PlaylistPresenter.CreateRequest

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var place: PlaylistPlace = .device
    @State private var server: MusicSourceRule.Server?
    @State private var busy = false
    @FocusState private var nameFocused: Bool

    /// One row per place, and with several servers one server row each:
    /// "Where?" names the server by the name it reports.
    private struct Option: Identifiable {
        let place: PlaylistPlace
        let server: MusicSourceRule.Server?
        /// Stable handles: one server keeps the handle of before.
        let id: String
    }

    private var options: [Option] {
        request.places.flatMap { option -> [Option] in
            guard option == .server, request.servers.count > 1 else {
                return [Option(place: option, server: option == .server ? request.servers.first : nil,
                               id: option.rawValue)]
            }
            return request.servers.map { Option(place: .server, server: $0, id: "server-\($0)") }
        }
    }

    private static func serverName(_ server: MusicSourceRule.Server) -> String {
        let music = AppSession.shared.musicProvider(serving: .one(server))
        return music.sourceNames[music.providerId] ?? music.providerId
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                    .focused($nameFocused)
                    .accessibilityIdentifier("new-playlist-name")
            }
            // One place = no choice to make; the single explanation still
            // stands, as the footer of the name section.
            if request.places.count > 1 {
                Section {
                    ForEach(options) { option in
                        Button {
                            place = option.place
                            server = option.server
                        } label: {
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 2) {
                                    if request.servers.count > 1, let named = option.server {
                                        Text(Self.title(option.place)).foregroundStyle(.primary)
                                            + Text(verbatim: " · \(Self.serverName(named))").foregroundStyle(.secondary)
                                    } else {
                                        Text(Self.title(option.place)).foregroundStyle(.primary)
                                    }
                                    Text(Self.explanation(option.place))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if place == option.place, server == option.server {
                                    Image(systemName: "checkmark").foregroundStyle(AppTheme.accent)
                                }
                            }
                        }
                        .accessibilityIdentifier("new-playlist-place-\(option.id)")
                    }
                } header: {
                    Text("Where")
                }
            } else if let only = request.places.first {
                Section { Text(Self.explanation(only)).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("New Playlist")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
                    .disabled(busy)
                    .accessibilityIdentifier("playlist-dialog-cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Create") {
                    Task {
                        busy = true
                        // Closes what asked for the list once it stands.
                        _ = await PlaylistPresenter.shared
                            .create(name: name, place: place, server: server,
                                    ids: request.ids, titles: request.titles)
                        busy = false
                    }
                }
                .disabled(busy)
                .accessibilityIdentifier("new-playlist-create")
            }
        }
        .onAppear {
            place = request.place
            server = request.servers.first
            nameFocused = true
        }
        .task { await preselectLastChangedServer() }
    }

    /// With several servers to choose from, the one whose playlist changed
    /// last is preselected; unknown moments keep the first.
    private func preselectLastChangedServer() async {
        guard request.servers.count > 1, request.place == .server else { return }
        let pickedBefore = server.map { "\($0)" } ?? ""
        var stamped: [(server: MusicSourceRule.Server, changedAt: Double?)] = []
        for candidate in request.servers {
            let provider = AppSession.shared.musicProvider(serving: .one(candidate))
            let lists = await FetchAnswer.of("playlists for the preselection", logger: .music) { try await provider.allPlaylists() }
            stamped += (lists.value ?? []).map { (candidate, $0.changedAt) }
        }
        // A server the person picked while the lists loaded stays picked.
        guard AskedStill.current(asked: pickedBefore, now: server.map { "\($0)" } ?? "") else { return }
        if place == .server, let latest = PlaylistDestination.lastChanged(stamped) { server = latest }
    }

    /// The two worlds by name: a server playlist, and a Mär playlist. Not
    /// "local": a Mär playlist travels between the devices.
    static func title(_ place: PlaylistPlace) -> LocalizedStringKey {
        switch place {
        case .server: return "Server playlist"
        case .device: return "Mär playlist"
        }
    }

    static func explanation(_ place: PlaylistPlace) -> LocalizedStringKey {
        switch place {
        case .server:
            return "Holds your server's music only, and every client of that server sees it."
        case .device:
            return "Mixes everything (server music, open catalogs and local files) and travels between your devices over iCloud or Mär Sync. Other apps on your server do not see it."
        }
    }
}
