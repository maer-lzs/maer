// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Combine
import Foundation
import SwiftUI
import Testing
@testable import Maer

/// Work that does not hear its cancellation and answers when it is let go,
/// everyone who waits for it.
private actor DeafWork {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    func answer() async -> Int {
        if !isOpen { await withCheckedContinuation { waiting.append($0) } }
        return 1
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

/// The lists of the music page follow the server and the account they came
/// from, and a list that did not come is no empty one.
@MainActor
struct MusicPageListTests {
    /// A music server whose lists, account and failures a case sets.
    @MainActor private final class Server {
        var account = 0
        var reachable = true
        var albums = ["a"]
        var failing: [String: any Error] = [:]
        var shelves: [MusicShelf] = []
        let changed = PassthroughSubject<Void, Never>()
        private(set) var albumQuestions = 0
        private(set) var artistQuestions = 0
        private(set) var playlistQuestions = 0
        /// Runs once inside the next question for albums, before its answer.
        var duringAlbums: (() async -> Void)?

        static func title(_ id: String) -> Maer.LibraryItem { Maer.LibraryItem(id: "sub:album:\(id)", media: nil, addedAt: nil) }

        func answer<Value>(_ list: String, _ value: Value) throws -> Value {
            if let error = failing[list] { throw error }
            return value
        }

        var source: MusicSource {
            MusicSource(
                albumsPage: { [self] _, _, _ in
                    albumQuestions += 1
                    let held = albums
                    let step = duringAlbums
                    duringAlbums = nil
                    await step?()
                    return MusicPage(try answer("albums", held.map { Self.title($0) }))
                },
                shelf: { [self] shelf, _ in
                    shelves.append(shelf)
                    return try answer(shelf == .newest ? "newest" : "recent", [Self.title("shelf")])
                },
                artists: { [self] in
                    artistQuestions += 1
                    return try answer("artists", [])
                },
                playlists: { [self] in
                    playlistQuestions += 1
                    return try answer("playlists", [])
                },
                reachable: { [self] in reachable },
                account: { [self] in account },
                changed: { [self] in changed })
        }
    }

    private static let artist = MusicArtist(id: "1", itemId: "sub:artist:1", name: "One", albumCount: 1)

    @Test("an account switched while the first load is on its way: the page shows the new account's albums")
    func aSwitchDuringTheFirstLoad() async {
        let server = Server()
        let page = MusicViewModel(source: server.source)
        server.duringAlbums = {
            server.account = 1
            server.albums = ["new"]
            await page.sourcesChanged()
        }
        await page.loadIfNeeded()
        #expect(page.albums.map(\.id) == ["sub:album:new"], "the page shows the former account's albums or none")
        #expect(!page.isLoading)
    }

    @Test("a server that goes away takes its lists along, also the answer still on its way")
    func aServerGoneDropsItsLists() async {
        let server = Server()
        let page = MusicViewModel(source: server.source)
        await page.reload()
        await eventually("the page is full") { !page.newest.isEmpty && !page.recent.isEmpty }
        server.reachable = false
        await page.sourcesChanged()
        #expect(page.serverMissingHere)
        #expect(page.albums.isEmpty && page.newest.isEmpty && page.recent.isEmpty, "lists of a server that is gone stay")

        server.reachable = true
        server.duringAlbums = {
            server.reachable = false
            await page.sourcesChanged()
        }
        await page.reload()
        #expect(page.albums.isEmpty, "a late answer filled the page of a server that is gone")
        #expect(page.serverMissingHere && !page.isLoading)
    }

    @Test("a list beside the albums that does not come is said, and the albums stay",
          arguments: ["newest", "recent", "artists", "playlists"])
    func aFailedListIsSaid(_ list: String) async {
        let server = Server()
        server.failing[list] = URLError(.timedOut)
        let page = MusicViewModel(source: server.source)
        await page.reload()
        #expect(page.errorText == ErrorSentence.of(URLError(.timedOut)), "\(list) failed without a word")
        #expect(page.albums.count == 1, "the failure took the albums away")
    }

    @Test("a cancelled list is no failure")
    func aCancelledListIsNotSaid() async {
        let server = Server()
        server.failing["artists"] = CancellationError()
        let page = MusicViewModel(source: server.source)
        await page.reload()
        #expect(page.errorText == nil)
    }

    @Test("the page asks only for the shelves it shows")
    func onlyShownShelvesAreAsked() async {
        let server = Server()
        await MusicViewModel(source: server.source).reload()
        #expect(Set(server.shelves) == [.newest, .recent], "a shelf nobody sees was asked: \(server.shelves)")
    }

    @Test("a pull to refresh the server did not answer renews no cover")
    func noCoverIsRenewedWithoutAnAnswer() async {
        let server = Server()
        let page = MusicViewModel(source: server.source)
        await page.reload()
        #expect(!page.coversToRenew().isEmpty, "the precondition: an answered refresh renews")
        server.failing["albums"] = URLError(.timedOut)
        await page.reload()
        #expect(page.albums.count == 1, "the precondition: the albums stay")
        #expect(page.coversToRenew().isEmpty, "the kept covers go although no new ones can come")
    }

    @Test("a pull to refresh renews covers only after the server answered")
    func theCoversGoAfterTheAnswer() async {
        let server = Server()
        let page = MusicViewModel(source: server.source)
        await page.reload()
        var renewed = 0, renewedAtTheQuestion = 0
        server.duringAlbums = { renewedAtTheQuestion = renewed }
        await page.refresh(renewing: { _ in renewed += 1 })
        #expect(renewedAtTheQuestion == 0 && renewed > 0, "the covers go before the server answered")
    }

    @Test("an empty library is asked once, also when a list beside it does not come")
    func anEmptyLibraryIsAskedOnce() async {
        let server = Server()
        server.albums = []
        server.failing["playlists"] = URLError(.timedOut)
        let page = MusicViewModel(source: server.source)
        await page.loadIfNeeded()
        #expect(page.errorText != nil, "the precondition: the failed list is said")
        #expect(server.albumQuestions == 1, "the whole library is asked again for a list beside it")
    }

    @Test("the open page of all playlists reads them again when they changed")
    func theOpenPageReadsAgain() async {
        let server = Server()
        // Opened with a list: an empty page asks of its own accord.
        let hosted = Self.playlistsPage([Self.playlist], source: server.source)
        defer { hosted.close() }
        // Sent until it is heard: the page listens only once it stands.
        await eventually("the page reads the lists again") {
            server.changed.send()
            return server.playlistQuestions > 0
        }
    }

    private static let playlist = MusicPlaylist(id: "1", itemId: "sub:playlist:1", name: "One", songCount: 1, duration: nil, changedAt: nil)

    private static func playlistsPage(_ playlists: [MusicPlaylist], source: MusicSource) -> HostedView {
        HostedView(MusicPlaylistsView(playlists: playlists, playerCoordinator: CoordinatorRig.make(provider: MockProvider()),
                                      source: source).environment(\.itemRouter, .empty))
    }

    @Test("the page of all playlists asks for what did not come, and not for what it holds")
    func theEmptyPlaylistsPageAsks() async {
        let server = Server()
        let full = Self.playlistsPage([Self.playlist], source: server.source)
        defer { full.close() }
        let empty = Self.playlistsPage([], source: server.source)
        defer { empty.close() }
        await eventually("the empty page asks") { server.playlistQuestions > 0 }
        #expect(server.playlistQuestions == 1, "the full page asked too")
    }

    @Test("a list beside the albums that does not hear its cancellation does not hold back the page's sentence", .timeLimit(.minutes(1)))
    func aDeafShelfDoesNotHoldThePage() async {
        let work = DeafWork()
        let page = MusicViewModel(source: MusicSource(
            albumsPage: { _, _, _ in throw URLError(.timedOut) },
            shelf: { _, _ in
                _ = await work.answer()
                return []
            },
            artists: { [] }, playlists: { [] }, reachable: { true }))
        let load = Task { await page.reload() }
        await eventually("the page says what failed, without waiting for the list") { page.errorText != nil && !page.isLoading }
        await work.open()
        await load.value
    }

    @Test("the artists page asks for what did not come, and not for what it holds")
    func theArtistsPageAsksItself() async {
        let server = Server()
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        func page(_ artists: [MusicArtist]) -> HostedView {
            HostedView(MusicArtistsView(artists: artists, playerCoordinator: coordinator, source: server.source)
                .environment(\.itemRouter, .empty))
        }
        let full = page([Self.artist])
        defer { full.close() }
        let empty = page([])
        defer { empty.close() }
        await eventually("the empty page asks") { server.artistQuestions > 0 }
        #expect(server.artistQuestions == 1, "the full page asked too")
    }

    @Test("the artists page shows its own answer over the artists it was opened with, and none of a server that is gone")
    func theArtistsFollowTheServer() {
        let other = MusicArtist(id: "2", itemId: "sub:artist:2", name: "Two", albumCount: nil)
        func held(_ asked: [MusicArtist]?, missing: Bool = false) -> [String] {
            MusicArtistsView.held(asked: asked, opened: [Self.artist], serverMissing: missing).map(\.id)
        }
        #expect(held(nil) == ["1"])
        #expect(held([other]) == ["2"], "the former account's artists stay")
        #expect(held([]).isEmpty)
        #expect(held(nil, missing: true).isEmpty, "the artists of a server that is gone stay")
    }

    /// What the second page of a library of 140 albums does.
    nonisolated enum SecondPage: CaseIterable { case comes, fails, isCancelled, repeatsTheFirst }

    /// What the page counts while its second page is asked.
    @MainActor private final class Watch {
        weak var model: MusicViewModel?
        var secondAsked = false
        var totalMeanwhile: Int?
    }

    @Test("the albums are counted once every page came, never a part of them as the whole", arguments: SecondPage.allCases)
    func onlyAWholeLibraryIsCounted(_ second: SecondPage) async {
        let first = (0..<100).map { Server.title("\($0)") }
        let rest = (100..<140).map { Server.title("\($0)") }
        let watch = Watch()
        var source = Server().source
        source.albumsPage = { _, offset, _ in
            guard offset > 0 else { return MusicPage(first) }
            watch.secondAsked = true
            watch.totalMeanwhile = watch.model?.albumTotal
            switch second {
            case .comes: return MusicPage(rest)
            case .fails: throw URLError(.timedOut)
            case .isCancelled: throw CancellationError()
            case .repeatsTheFirst: return MusicPage(first)
            }
        }
        let model = MusicViewModel(source: source)
        watch.model = model
        await model.reload()
        #expect(watch.secondAsked, "the precondition: the second page is asked")
        #expect(watch.totalMeanwhile == nil, "the first page counts as the library while the second is on its way")
        #expect(model.albumTotal == (second == .comes ? 140 : nil))
        let entries = MusicLibraryEntry.all(artists: [], albumCount: model.albumTotal, playlists: [], playlistCount: 0, downloaded: 0)
        #expect(entries.first { $0.route == .albums }?.count == model.albumTotal, "the tile shows another number")
    }

    @Test("the page of all playlists follows the server, and keeps its lists when the server does not answer")
    func thePlaylistsAreReadAgain() async {
        func list(_ name: String) -> MusicPlaylist {
            MusicPlaylist(id: "1", itemId: "sub:playlist:1", name: name, songCount: 1, duration: nil, changedAt: nil)
        }
        let after = [list("After")]
        var source = Server().source
        source.playlists = { after }
        #expect(await MusicPlaylistsView.reread([list("Before")], from: source).map(\.name) == ["After"],
                "a renamed list keeps its former name")
        source.playlists = { throw URLError(.timedOut) }
        #expect(await MusicPlaylistsView.reread([list("Before")], from: source).map(\.name) == ["Before"],
                "no answer took the lists away")
        source.reachable = { false }
        #expect(await MusicPlaylistsView.reread([list("Before")], from: source).isEmpty, "the lists of a server that is gone stay")
    }
}

/// Making, filling, emptying and deleting a playlist.
@MainActor
struct PlaylistEditTests {
    private func server() -> InMemoryMusicServer {
        let server = InMemoryMusicServer()
        server.songs = ["sub:song:1": [InMemoryMusicServer.song("sub:song:1", "One")]]
        return server
    }

    private func create(on server: InMemoryMusicServer, with presenter: PlaylistPresenter) async -> Bool {
        await presenter.create(name: "Evening", place: .server, server: .subsonic, ids: ["sub:song:1"], titles: [:], answering: server)
    }

    @Test("once a list stands, what asked for it is gone; a list not made keeps it open", arguments: [false, true])
    func theCreatedListClosesTheSheet(refused: Bool) async {
        let server = server()
        if refused { server.refuses = [.create] }
        let presenter = PlaylistPresenter()
        presenter.adding = PlaylistPresenter.AddRequest(ids: ["sub:song:1"], titles: [:])
        #expect(await create(on: server, with: presenter) == !refused)
        #expect((presenter.adding == nil) == !refused, "the add sheet stands where it should not, or left too early")
    }

    @Test("a server that makes the list without naming it: the list is found and filled, not reported as failed")
    func anUnnamedListIsFound() async {
        let server = server()
        server.namesNewLists = false
        let presenter = PlaylistPresenter()
        #expect(await create(on: server, with: presenter), "the form stays open over a list that stands")
        #expect(presenter.message == nil)
        #expect(Array(server.lists.values) == [.init(name: "Evening", songs: ["sub:song:1"])])
    }

    @Test("an unnamed list beside an older one of its name: neither is filled, and the sentence says so")
    func anAmbiguousListIsNotFilled() async {
        let server = server()
        server.namesNewLists = false
        server.lists["older"] = .init(name: "Evening", songs: [])
        let presenter = PlaylistPresenter()
        #expect(await create(on: server, with: presenter), "the form stays open over a list that stands")
        #expect(server.lists.values.map(\.songs) == [[], []], "the title landed in a list nobody meant")
        #expect(presenter.message == String(localized: "Playlist created, but the title was not added."))
    }

    @Test("an unnamed list the server does not show: it stands all the same, and the sentence says so")
    func anUnseenListStands() async {
        let server = server()
        server.namesNewLists = false
        server.refuses = [.playlists]
        let presenter = PlaylistPresenter()
        #expect(await create(on: server, with: presenter), "a second try makes a second list")
        #expect(presenter.message == String(localized: "Playlist created, but the title was not added."))
    }

    @Test("a sheet opened while the server still works on the list before stays open")
    func aLaterSheetStays() async {
        let server = server()
        let presenter = PlaylistPresenter()
        presenter.adding = PlaylistPresenter.AddRequest(ids: ["sub:song:1"], titles: [:])
        server.whileCreating = { presenter.adding = PlaylistPresenter.AddRequest(ids: ["sub:song:2"], titles: [:]) }
        #expect(await create(on: server, with: presenter))
        #expect(presenter.adding?.ids == ["sub:song:2"], "the late answer closed the next sheet")
    }

    @Test("a release whose detail does not come is counted, a work needs none, a stored detail answers for it")
    func anUnloadedReleaseIsCounted() async {
        let id = FreeCatalog.archivePrefix + "witness-unloaded"
        let dead = ItemRouter(provider: { _ in UnreachableProvider() })
        let out = await PlaylistPresenter.expandedForDevice([id], router: dead)
        #expect(out.ids.isEmpty && out.unloaded == 1, "a release nobody could read stands in the list as a song")
        let work = await PlaylistPresenter.expandedCatalogRelease(id, router: dead, archiveForm: { _ in .work })
        #expect(work.ids == [id] && work.loaded)
        let detail = LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: nil, duration: nil, chapters: nil, tracks: nil),
                                       userMediaProgress: nil)
        let stored = await PlaylistPresenter.expandedCatalogRelease(id, router: dead, archiveForm: { _ in nil }, stored: { _ in detail })
        #expect(stored.ids == [id] && stored.loaded, "a downloaded work does not go into a list offline")
    }

    @Test("an album whose songs do not come is not put into a list as if it were a song")
    func anUnloadedAlbumIsNotAdded() async throws {
        let stand = try await SubsonicStand.start(
            ["getAlbum": #""album": {"id": "a", "name": "A", "song": [{"id": "s1", "title": "One"}]}"#])
        defer { stand.stop() }
        let folder = try OwnFolder()
        defer { folder.remove() }
        let own = OwnDefaults()
        defer { own.remove() }
        let store = MaerPlaylists(database: folder.database(), defaults: own.defaults)
        let list = store.create(name: "Evening")
        let presenter = PlaylistPresenter()
        func add(_ id: String) async {
            await presenter.addToDevice([id], titles: [:], listId: list.id, listName: "Evening",
                                        server: { _ in stand.provider }, store: store)
        }
        stand.refuse("getAlbum")
        await add("sub:album:a")
        #expect(store.playlist(id: list.id)?.itemIds == [], "the album stands in the list as an entry")
        #expect(presenter.message == String(localized: "Adding to the playlist did not fully work. Try again."))

        stand.refuse("getAlbum", false)
        await add("sub:album:a")
        #expect(store.playlist(id: list.id)?.itemIds == ["sub:song:s1"], "the album's song did not land")
        await add("sub:song:s2")
        #expect(store.playlist(id: list.id)?.itemIds == ["sub:song:s1", "sub:song:s2"], "a song asks for songs")
    }

    @Test("a downloaded album goes into a list as its songs while its server is silent")
    func aDownloadedAlbumIsAddedOffline() async throws {
        let stand = try await SubsonicStand.start(["getAlbum": #""album": {"id": "a", "name": "A", "song": []}"#])
        defer { stand.stop() }
        stand.block("getAlbum", true)
        let folder = try OwnFolder()
        defer { folder.remove() }
        let own = OwnDefaults()
        defer { own.remove() }
        let store = MaerPlaylists(database: folder.database(), defaults: own.defaults)
        let list = store.create(name: "Evening")
        let added = await PlaylistPresenter().addToDevice(["sub:album:a"], titles: [:], listId: list.id, listName: "Evening",
                                                          server: { _ in stand.provider }, store: store,
                                                          stored: { ShuffleEmptyPoolTests.kept($0) })
        #expect(added)
        #expect(store.playlist(id: list.id)?.itemIds == ["sub:song:s0", "sub:song:s1"], "the songs on the device did not land")
    }

    @Test("a removed title is told to the lists that show the playlist and marks it until an answer with titles follows")
    func aRemovalIsTold() async {
        let server = InMemoryMusicServer()
        let id = "sub:playlist:\(UUID().uuidString)"
        server.lists[String(id.dropFirst("sub:playlist:".count))] = .init(name: "Evening", songs: ["1", "2", "3"])
        var told = 0
        let hearing = server.librarySynced.sink { told += 1 }
        defer { hearing.cancel() }

        server.refuses = [.remove]
        #expect(await MusicAlbumView.remove(trackAt: 0, from: id, on: server) != nil)
        #expect(MusicAlbumView.removedHere[id] == nil, "a refused removal marks the list")

        server.refuses = []
        #expect(await MusicAlbumView.remove(trackAt: 0, from: id, on: server) == nil)
        #expect(told == 2, "the lists do not learn of the removal")
        let first = MusicAlbumView.removedHere[id]
        #expect(first != nil, "the kept detail brings the last title back")

        // The second title goes before the answer after the first one lands.
        #expect(await MusicAlbumView.remove(trackAt: 0, from: id, on: server) == nil)
        MusicAlbumView.answered(id, trackCount: 1, since: first)
        let second = MusicAlbumView.removedHere[id]
        #expect(second != nil, "an answer from before the last removal ends its mark")
        MusicAlbumView.answered(id, trackCount: 0, since: second)
        #expect(MusicAlbumView.removedHere[id] != nil, "an empty answer ends the mark it needs")
        MusicAlbumView.answered(id, trackCount: 1, since: second)
        #expect(MusicAlbumView.removedHere[id] == nil, "the mark outlives a list that is full again")
    }

    @Test("favourites that were not read are no no: the state is unknown until the server answers")
    func unreadFavouritesAreUnknown() async throws {
        let stand = try await SubsonicStand.start(["getStarred2": #""starred2": {"album": [{"id": "al-1", "name": "A"}]}"#])
        defer { stand.stop() }
        stand.refuse("getStarred2")
        #expect(await stand.provider.isStarred(itemId: "sub:album:al-1") == nil, "a failed read says the album is no favourite")
        stand.refuse("getStarred2", false)
        #expect(await stand.provider.isStarred(itemId: "sub:album:al-1") == true)
        #expect(await stand.provider.isStarred(itemId: "sub:album:al-2") == false)
    }

    /// The way through the pages, as the tab holds it.
    @MainActor @Observable final class Way {
        var pages: [String] = []
        /// Whether the page was on the screen.
        @ObservationIgnored var shown = false
    }

    private struct Pages: View {
        @Bindable var way: Way
        let store: MaerPlaylists
        let coordinator: PlayerCoordinator

        var body: some View {
            NavigationStack(path: $way.pages) {
                Color.clear.navigationDestination(for: String.self) { id in
                    MaerPlaylistPage(playlistId: id, playerCoordinator: coordinator, store: store)
                        .onAppear { way.shown = true }
                }
            }
        }
    }

    @Test("the page of a list closes when its list is deleted")
    func theDeletedListClosesItsPage() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let own = OwnDefaults()
        defer { own.remove() }
        let store = MaerPlaylists(database: folder.database(), defaults: own.defaults)
        let list = store.create(name: "Evening")
        let way = Way()
        way.pages = [list.id]
        let view = HostedView(Pages(way: way, store: store, coordinator: CoordinatorRig.make(provider: MockProvider())))
        defer { view.close() }
        await eventually("the page of the list is up") { way.shown }
        #expect(way.pages == [list.id], "the precondition: the page stands while its list does")
        store.delete(playlistId: list.id)
        await eventually("the page of the deleted list is closed") { way.pages.isEmpty }
    }

    @Test("the count of a list reads as one, as many and not at all where the server states none")
    func theCountReads() {
        func source(_ count: Int?) -> PlaylistCardSource {
            .server(MusicPlaylist(id: "1", itemId: "sub:playlist:1", name: "L", songCount: count, duration: nil, changedAt: nil))
        }
        #expect(source(nil).countText.isEmpty, "a count nobody stated reads as an empty list")
        #expect(source(1).countText == String(localized: "\(1) tracks"))
        // Tells one from many only where the tests run in English: in German
        // both read "Titel".
        #expect(source(1).metaLine == String(localized: "\(1) tracks"), "one track reads as many")
        #expect(source(nil).metaLine.isEmpty)
        #expect(source(18).countText.hasPrefix("18 "))
        #expect(PlaylistPresentation.offersShuffle(trackCount: nil), "a list without a stated count offers no shuffle")
        #expect(!PlaylistPresentation.offersShuffle(trackCount: 0))
    }

    @Test("free music asks again for a shelf that was never answered, not for an empty or a failed one")
    func theOpenShelvesAreAsked() {
        let keys = CatalogGenreAxis.musicShelves.map(\.key)
        let all = Dictionary(uniqueKeysWithValues: keys.map { ($0, [Maer.LibraryItem]()) })
        #expect(FreeJamendoPage.lacksShelves(rows: [:], failures: [:]), "a page left while loading never fills")
        #expect(!FreeJamendoPage.lacksShelves(rows: all, failures: [:]))
        let failed = Dictionary(uniqueKeysWithValues: keys.map { ($0, "no answer") })
        #expect(!FreeJamendoPage.lacksShelves(rows: [:], failures: failed))
    }
}

/// What the lyrics keep, and for whom.
@MainActor
@Suite(.ownStores)
struct LyricsMemoryTests {
    @MainActor private final class Host {
        var lyrics: SongLyrics?
        var asked = 0
        var server = "one.example"
        var isConnected = true
    }

    private func service(_ host: Host, in folder: OwnFolder) -> LyricsService {
        LyricsService(askServer: { _, _ in host.asked += 1; return host.lyrics },
                      isConnected: { host.isConnected }, serverOf: { _ in host.server }, folder: folder.url)
    }

    private func ask(_ service: LyricsService) async -> String? {
        await service.lyrics(songId: "7", itemId: "sub:song:7", artist: nil, title: nil, duration: 60)?.lines.first?.text
    }

    @Test("a no from the time the online lookup was off does not outlast switching it on")
    func theNoIsAskedAgain() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let host = Host()
        let service = service(host, in: folder)
        AppStorageKeys.musicLyricsOnlineLookupValue = false
        #expect(await ask(service) == nil)
        #expect(await ask(service) == nil)
        #expect(host.asked == 1, "the precondition: the no is kept")
        AppStorageKeys.musicLyricsOnlineLookupValue = true
        _ = await ask(service)
        #expect(host.asked == 2, "the kept no answers a question that was never asked")
    }

    @Test("the same song number on another server has lyrics of its own")
    func eachServerHasItsLyrics() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let host = Host()
        let service = service(host, in: folder)
        host.lyrics = SongLyrics(synced: false, lines: [LyricsLine(start: nil, text: "First")])
        #expect(await ask(service) == "First")
        host.server = "two.example"
        host.lyrics = SongLyrics(synced: false, lines: [LyricsLine(start: nil, text: "Second")])
        #expect(await ask(service) == "Second", "the other server's song shows the first one's words")
        host.server = "one.example"
        #expect(await ask(service) == "First")
        #expect(host.asked == 2, "a kept answer was asked again")
    }

    @Test("words kept without their server answer offline, and online the server is asked")
    func unnamedWordsAnswerOffline() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let kept = #"{"fetchedAt": \#(Date().timeIntervalSince1970), "lyrics": {"synced": false, "lines": [{"text": "Kept"}]}}"#
        _ = try folder.write(Data(kept.utf8), to: "\(PodcastIdentity.stableHash("lyrics:7")).json")
        let host = Host()
        let service = service(host, in: folder)
        host.isConnected = false
        #expect(await ask(service) == "Kept", "the words kept for a journey are gone without a network")
        host.isConnected = true
        host.lyrics = SongLyrics(synced: false, lines: [LyricsLine(start: nil, text: "Asked")])
        #expect(await ask(service) == "Asked", "words of an unknown server stand for this one's")
    }

    @Test("a body the open service did not write says nothing about the song, an instrumental is a no")
    func theBodyOfTheOpenService() {
        func answer(_ body: String) -> LyricsService.FallbackAnswer { LyricsService.answer(of: Data(body.utf8), duration: 60) }
        #expect(answer("<html>Sign in</html>").outcome == .failed, "a sign-in page is kept as a song without lyrics")
        let instrumental = answer(#"{"instrumental": true}"#)
        #expect(instrumental.outcome == .answered && instrumental.lyrics == nil)
        let plain = answer(#"{"plainLyrics": "One\nTwo", "duration": 60}"#)
        #expect(plain.outcome == .answered && plain.lyrics?.lines.map(\.text) == ["One", "Two"])
    }

    @Test("the open service's no such track is an answer, a throttle or a fault is none")
    func theStatusOfTheOpenService() {
        #expect(LyricsService.outcome(status: 404) == .answered)
        for status in [429, 500, nil] as [Int?] {
            #expect(LyricsService.outcome(status: status) == .failed, "\(status ?? 0) counts as an answer")
        }
    }
}

/// What the pages of the two music servers do and say.
@MainActor
@Suite(.ownStores)
struct MusicSourcePageTests {
    @Test("one Quick Connect sign-in at a time")
    func oneQuickConnect() {
        #expect(JellyfinSourceView.startsQuickConnect(running: false, isTesting: false))
        #expect(!JellyfinSourceView.startsQuickConnect(running: true, isTesting: false), "a second sign-in starts beside the first")
        #expect(!JellyfinSourceView.startsQuickConnect(running: false, isTesting: true))
    }

    @Test("the check stores a draft and an emptied key field, and nothing else")
    func theCheckStoresTheEmptiedKey() {
        func stores(_ draft: Bool, _ key: String, _ atOpen: String) -> Bool {
            SubsonicSourceView.storesBeforeAsking(hasDraft: draft, apiKey: key, apiKeyAtOpen: atOpen)
        }
        #expect(stores(false, "", "k"), "the check signs in with the key that was taken out")
        #expect(stores(true, "k", "k"))
        #expect(!stores(false, "k", "k"))
        #expect(!stores(false, "", ""))
    }

    @Test("a failed sign-in over an address that lost its encryption says so first")
    func theDroppedEncryptionIsSaid() {
        let refused = (message: "Refused. (401)", isError: true)
        #expect(SourcePageWrite.afterSignIn(refused, dropped: true) == "\(ErrorSentence.encryptionDropped) Refused. (401)",
                "the refusal hides why the password was gone")
        #expect(SourcePageWrite.afterSignIn(refused, dropped: false) == "Refused. (401)")
        #expect(SourcePageWrite.afterSignIn((message: "Connected.", isError: false), dropped: true) == "Connected.")
    }

    @Test("libraries that did not come say so with the code, a cancel says nothing")
    func theLibrariesFailWithTheirCode() {
        #expect(SubsonicSourceView.sentence(ofLibraries: FetchAnswer<Int>.from(URLError(.timedOut)))?.hasSuffix(" (-1001)") == true)
        #expect(SubsonicSourceView.sentence(ofLibraries: FetchAnswer<Int>.from(CancellationError())) == nil)
    }

    @Test("libraries that cannot be asked for say why")
    func theLibrariesSayWhy() {
        func why(reachable: Bool = false, hasDraft: Bool = false) -> String? {
            SubsonicSourceView.whyNotAsked(reachable: reachable, hasDraft: hasDraft)
        }
        #expect(why(reachable: true, hasDraft: true) == nil, "the stored account is asked while a draft stands")
        #expect(why(hasDraft: true) == String(localized: "Sign in first, then the libraries can be loaded."))
        #expect(why() == SourceReadiness.address.sentence, "a page without an address loads without a word")
        AppStorageKeys.subsonicServerURLValue = "https://music.example.org"
        AppStorageKeys.subsonicUsernameValue = "listener"
        AppStorageKeys.subsonicEnabledValue = false
        #expect(why() == SourceReadiness.switchedOff.sentence)
    }
}
#endif
