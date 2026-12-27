// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// What stands after a failure, a change of the languages, a restart or a
/// choice made meanwhile.
@MainActor
@Suite(.ownStores)
struct CatalogStandsTests {
    // MARK: - The radio plays of the broadcasters

    /// The directory, answered per storefront.
    private final class Directory {
        var asked: [String] = []
        var failing: Set<String> = []
        func search(_ term: String, _ storefront: String) throws -> [PodcastSearchResult] {
            asked.append("\(storefront) \(term)")
            if failing.contains(storefront) { throw URLError(.timedOut) }
            guard storefront == "gb" else { return [] }
            return [PodcastSearchResult(title: "Play", author: "BBC Sounds", artworkURL: nil, feedURL: "https://example.org/play.xml",
                                        categories: ["Drama"])]
        }
    }

    @Test("a storefront of two languages is searched in both, and another language asks again")
    func everyLanguageOfAStorefront() async {
        let directory = Directory()
        let store = OERRLiveStore { try directory.search($0, $1) }
        await Reachability.$assumed.withValue(true) {
            await store.ensureLoaded(forLanguages: ["fr", "nl", "it"])
            #expect(directory.asked.contains("be hoorspel") && directory.asked.contains("be fiction radiophonique"), "\(directory.asked)")
            #expect(directory.asked.contains("ch radiodramma") && directory.asked.contains("ch fiction radiophonique"))
            let first = directory.asked.count
            await store.ensureLoaded(forLanguages: ["fr", "nl"])
            #expect(directory.asked.count == first, "languages already asked are asked again")
            await store.ensureLoaded(forLanguages: ["fr", "en"])
            #expect(directory.asked.contains("gb drama"), "a language chosen later waits for the next start of the app")
        }
    }

    @Test("a second pass that partly fails keeps what the first one found")
    func aPartialPassKeeps() async {
        let directory = Directory()
        let store = OERRLiveStore { try directory.search($0, $1) }
        func stands() -> Bool { store.current(forLanguages: ["en"]).contains { $0.feedURL == "https://example.org/play.xml" } }
        await Reachability.$assumed.withValue(true) {
            directory.failing = ["au"]
            await store.ensureLoaded(forLanguages: ["en"])
            #expect(stands(), "the precondition: the first pass shows its find")
            directory.failing = ["gb"]
            await store.ensureLoaded(forLanguages: ["en"])
            #expect(stands(), "a failed search took a tile away")
        }
    }

    // MARK: - The rows of the catalogues

    private static func item(_ id: String) -> LibraryItem { LibraryItem(id: id, media: nil, addedAt: nil) }

    @Test("rows from the database are not a load: after a failed pass the next occasion asks again")
    func keptRowsAreNoLoad() async throws {
        let rowStore = try await CatalogRowStore(connection: SQLiteConnection(path: ":memory:"))
        try await rowStore.replace(.gutenberg, items: [Self.item("gut:1")], atMs: 1)
        var asked = 0
        let store = FreeCatalogStore(rowStore: { rowStore }, online: { true }, loadSources: { publish in
            asked += 1
            var rows = CatalogSourceLoader.SourceRows()
            guard asked > 1 else {
                rows.failures[.gutenberg] = "offline"
                return rows
            }
            rows.gutenberg = [Self.item("gut:2")]
            publish?({ $0.gutenberg = [Self.item("gut:2")] })
            return rows
        }, runIndex: { _ in })
        await store.ensureSourcesLoaded()
        #expect(store.storedSourceRows.gutenberg.map(\.id) == ["gut:1"], "the precondition: the kept row stands")
        await store.ensureSourcesLoaded()
        #expect(asked == 2, "the return of the network asks nothing")
        #expect(store.storedSourceRows.gutenberg.map(\.id) == ["gut:2"])
        await store.ensureSourcesLoaded()
        #expect(asked == 2, "a loaded page asks on every open")
    }

    @Test("languages chosen while the rows load are not lost: the pass of the old ones does not count")
    func aChangeDuringTheLoad() async {
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let (gateOfSources, openSources) = AsyncStream.makeStream(of: Void.self)
        var asked = 0
        var askedSources = 0
        var whole = FreeCatalogLoader.Rows()
        whole.discoverBooks = [Self.item("lva:a")]
        whole.classical = [Self.item("lva:b")]
        whole.netlabels = [Self.item("lva:c")]
        whole.musopen = [Self.item("mso:1")]
        whole.freeMusic = [Self.item("jam:1")]
        let answer = whole
        let store = FreeCatalogStore(online: { true }, loadRows: {
            asked += 1
            if asked == 1 { for await _ in gate {} }
            return answer
        }, loadSources: { publish in
            askedSources += 1
            if askedSources == 1 { for await _ in gateOfSources {} }
            publish?({ $0.gutenberg = [Self.item("gut:1")] })
            var rows = CatalogSourceLoader.SourceRows()
            rows.gutenberg = [Self.item("gut:1")]
            return rows
        }, enabledRows: { [.books, .classical, .netlabels, .musopen, .freeMusic] }, runIndex: { _ in })
        let first = Task { await store.ensureLoaded() }
        let sources = Task { await store.ensureSourcesLoaded() }
        await eventually("both loads run") { asked == 1 && askedSources == 1 }
        store.invalidateForLanguageChange()
        open.finish()
        openSources.finish()
        await first.value
        await sources.value
        await store.ensureLoaded()
        await store.ensureSourcesLoaded()
        #expect(asked == 2, "the rows of the start page stay in the old languages")
        #expect(askedSources == 2, "the rows of the sources stay in the old languages")
        await store.ensureLoaded()
        await store.ensureSourcesLoaded()
        #expect(asked == 2 && askedSources == 2, "a whole pass is asked again")
    }

    // MARK: - The provider

    private static func provider(_ folder: OwnFolder) -> FreeCatalogProvider {
        FreeCatalogProvider(ablage: Ablage(directory: folder.url), enabledSources: { [] })
    }

    private static func failure(_ provider: FreeCatalogProvider, _ id: String) async -> (any Error)? {
        do {
            _ = try await provider.fetchItemDetail(itemId: id)
            return nil
        } catch { return error }
    }

    @Test("a title whose source is switched off is not gone", arguments: ["jam:5", "mso:7"])
    func switchedOffIsNotGone(id: String) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let provider = Self.provider(folder)
        provider.jamendoAllowed = { false }
        provider.musopenAllowed = { false }
        let refusal = try #require(await Self.failure(provider, id), "a title of a source switched off opened")
        #expect(!FreeCatalog.isGone(refusal), "the title is hidden as gone for a month")
        #expect(FreeCatalog.failureReason(refusal, online: true) == String(localized: "This source is off. Turn it on in Settings, under External Sources & Privacy."))
        provider.jamendoAllowed = { true }
        provider.musopenAllowed = { true }
        provider.fetchJamendoTrack = { _ in nil }
        provider.fetchMusopenRecording = { _ in nil }
        let gone = try #require(await Self.failure(provider, id))
        #expect(FreeCatalog.isGone(gone), "a title the source no longer has is not gone")
    }

    /// The first start of a run after a restart: no row showed the title, so
    /// its source has to name the sound. Continue, a playlist and the queue
    /// all open through this one question.
    @Test("a title begun or in a playlist opens after a restart with its source switched off; any other is not asked for",
          .ownStores, arguments: ["jam:5", "mso:7"], ["begun", "listed", "neither"])
    func anOwnTitleGoesOn(id: String, way: String) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let provider = Self.provider(folder)
        var asked = 0
        provider.jamendoAllowed = { false }
        provider.musopenAllowed = { false }
        provider.fetchJamendoTrack = { asked += 1; return JamendoTrack(id: $0, name: "N", artist_name: "A", image: nil,
                                                                      audio: "https://example.org/a.mp3", shareurl: nil, duration: 200) }
        provider.fetchMusopenRecording = { page in
            asked += 1
            return MusopenCatalog.Recording(pageId: page, title: "T", artistHTML: nil, duration: 200, licence: .publicDomain,
                                            audioURL: URL(string: "https://example.org/a.mp3")!, pageURL: nil)
        }
        let playlists = MaerPlaylists(database: folder.database())
        provider.isOwn = { FreeCatalogProvider.isOwn($0, playlists: playlists) }
        switch way {
        case "begun": ListeningStore.record(id, position: 40, duration: 200, atMs: 1_000)
        case "listed": _ = playlists.create(name: "Mine", itemIds: ["pod:1", id])
        default: _ = playlists.create(name: "Mine", itemIds: ["pod:1", id + "0"])
        }
        let isOwn = way != "neither"
        let failure = await Self.failure(provider, id)
        #expect((failure == nil) == isOwn, "\(String(describing: failure))")
        #expect((failure is FreeCatalog.SourceSwitchedOff) == !isOwn)
        #expect(asked == (isOwn ? 1 : 0))
    }

    @Test("a bar the index states after the row was shown closes the download, and its lift opens it")
    func aLateBarCounts() throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let provider = Self.provider(folder)
        let doc = ArchivePopularDoc(identifier: "late", title: ArchiveStringList(["T"]), creator: nil, downloads: 1, runtime: nil,
                                    licenseurl: "https://creativecommons.org/publicdomain/zero/1.0/", year: nil, subject: nil)
        let id = try #require(provider.remember(popular: doc)).id
        #expect(provider.mayKeep(itemId: id), "the precondition: the licence allows a copy")
        provider.indexAnswered(source: "librivox", barred: [id])
        #expect(!provider.mayKeep(itemId: id), "a title the service bars may be downloaded")
        provider.indexAnswered(source: "librivox", lifted: [id])
        #expect(provider.mayKeep(itemId: id))
    }

    @Test("after a restart an opened title keeps its cover, its licence and the page of its source")
    func aRestartKeepsTheCover() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let number = UUID().uuidString
        let book = LibriVoxBook(id: number, title: "T", language: "English", totaltimesecs: 60,
                                url_iarchive: "https://archive.org/details/reading", url_librivox: "https://librivox.org/reading", url_rss: nil,
                                authors: nil, sections: [.init(title: "One", listen_url: "https://example.org/1.mp3", playtime: "60")], genres: nil)
        let track = JamendoTrack(id: number, name: "Song", artist_name: "A", image: "https://usercontent.jamendo.com/?type=album&id=1&width=300",
                                 audio: "https://example.org/a.mp3", shareurl: nil, duration: 60)
        let first = Self.provider(folder)
        let reading = first.remember(book: book).id
        let song = try #require(first.remember(track: track)).id
        for id in [reading, song] { _ = try await first.fetchItemDetail(itemId: id) }
        await first.awaitPendingSave()

        let second = Self.provider(folder)
        #expect(second.libraryItem(forId: reading) != nil, "the precondition: the title itself is kept")
        for id in [reading, song] {
            #expect(second.coverURL(forItemId: id) != nil && second.coverURL(forItemId: id) == first.coverURL(forItemId: id), "\(id) lost its cover")
        }
        second.fetchLibriVoxBook = { _ in book }
        _ = try await second.fetchItemDetail(itemId: reading)
        #expect(second.licence(forItemId: reading) == first.licence(forItemId: reading), "the page of the title states no rights")
        #expect(second.sourceURL(forItemId: reading)?.absoluteString == "https://librivox.org/reading")
    }

    @Test("the cover address of a Jamendo title is kept as long as the title itself and no longer")
    func aJamendoCoverGoesWithItsTitle() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        func track(_ id: String, name: String = "Song") -> JamendoTrack {
            JamendoTrack(id: id, name: name, artist_name: "A", image: "https://usercontent.jamendo.com/?type=album&id=\(id)&width=300",
                         audio: "https://example.org/a.mp3", shareurl: nil, duration: 60)
        }
        let first = Self.provider(folder)
        let run = UUID().uuidString
        let song = try #require(first.remember(track: track(run))).id
        _ = try await first.fetchItemDetail(itemId: song)
        #expect(Artwork.Memo.answers(prefix: "catalogcover|")[song] != nil, "the precondition: the address is kept with the title")
        for number in 0..<CatalogKeptItems.cap {
            first.keep(LibraryItem(id: "lv:\(run)-\(number)", media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: "T", authorName: nil, narratorName: nil, seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                duration: nil, chapters: nil, tracks: nil), addedAt: nil))
        }
        #expect(Artwork.Memo.answers(prefix: "catalogcover|")[song] == nil, "an answer of Jamendo is kept without its title")
        await first.awaitPendingSave()

        // An address left behind by a title no longer kept goes at the start.
        Artwork.Memo.remember("catalogcover|" + song, value: "https://usercontent.jamendo.com/x", until: nil)
        let second = Self.provider(folder)
        #expect(second.coverURL(forItemId: song) == nil)
        #expect(Artwork.Memo.answers(prefix: "catalogcover|")[song] == nil)
    }

    @Test("a release opened without a row before it states its licence")
    func aReleaseStatesItsLicence() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let provider = Self.provider(folder)
        let url = "https://creativecommons.org/licenses/by/4.0/"
        let meta = try ArchiveDecoder.decodeMetadata(Data("""
        {"files": [{"name": "a.mp3", "length": "60", "title": "One", "format": "VBR MP3"}],
         "metadata": {"title": "T", "licenseurl": "\(url)", "year": "1999"}}
        """.utf8))
        let id = FreeCatalog.archivePrefix + "cold"
        _ = await provider.releaseSongs(albumId: id) { _ in meta }
        #expect(provider.licence(forItemId: id) != nil && provider.licence(forItemId: id) == FreeCatalog.licenceLabel(url))
    }

    // MARK: - Shuffle

    @Test("a title started while the shuffle still draws is not replaced by the draw")
    func aLateDrawGivesWay() async {
        var started = 0
        var asks = 0
        var ends = CatalogShuffle.Ends()
        ends.ask = { _ in asks += 1; return asks }
        ends.isNewest = { $1 == asks }
        ends.play = { _, _, _ in started += 1 }
        ends.albumSongs = { _ in [] }
        ends.heldTracks = { _ in nil }
        ends.archive = { _, _, _ in asks += 1; return [CatalogLoaderWitness.doc()] }
        ends.jamendo = { _, _, _ in asks += 1; return [CatalogLoaderWitness.track()] }
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        await CatalogShuffle.play(area: ArchiveMusicCatalog.netlabels, coordinator: coordinator, ends: ends)
        await CatalogShuffle.drawJamendo(tags: [], coordinator: coordinator, ends: ends)
        var opened: [String] = []
        await CatalogShuffle.playBook(source: .gutenberg, draw: { [Self.item("gut:1")] }, open: { opened.append($0.id) },
                                      fail: { Issue.record("\($0)") }, superseded: { true })
        #expect(started == 0 && opened.isEmpty, "the late draw took the place of the title chosen meanwhile")
        #expect(coordinator.loadError == nil)

        ends.archive = { _, _, _ in [CatalogLoaderWitness.doc()] }
        await CatalogShuffle.play(area: ArchiveMusicCatalog.netlabels, coordinator: coordinator, ends: ends)
        #expect(started == 1, "a draw nothing came before starts nothing")
    }

    @Test("a tile whose answer comes after something else was asked for starts nothing", arguments: [true, false])
    func aLateTapGivesWay(somethingElse: Bool) async {
        final class Wish { var mark = 0 }
        let wish = Wish()
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        var router = ItemRouter.empty
        router.provider = { _ in
            if somethingElse { wish.mark = coordinator.askToStart() }
            return MockProvider()
        }
        let before = coordinator.askToStart()
        await CatalogTap.open(item: Self.item("lva:one"), coordinator: coordinator,
                              pushMusicRoute: { _ in Issue.record("one track opened a page") }, router: router)
        if somethingElse {
            #expect(coordinator.isNewestAsk(wish.mark), "the late tap took the place of what was asked for meanwhile")
        } else {
            #expect(!coordinator.isNewestAsk(before + 1), "a tap nothing came after opens nothing")
        }
    }

    // MARK: - The database of the rows

    @Test("two first callers at once open the database once, and a failed open is tried again")
    func openedOnce() async throws {
        let opens = Mutex(0)
        let opened = CatalogRowStore.Opened {
            let nth = opens.withLock { $0 += 1; return $0 }
            for _ in 0..<20 { await Task.yield() }
            if nth == 1 { throw URLError(.unknown) }
            return try await CatalogRowStore(connection: SQLiteConnection(path: ":memory:"))
        }
        await #expect(throws: (any Error).self) { _ = try await opened.store() }
        async let one = opened.store()
        async let two = opened.store()
        let both = try await (one, two)
        #expect(both.0 === both.1)
        #expect(opens.withLock { $0 } == 2, "two connections to one file")
    }

    @Test("a damaged file of the rows is replaced: its rows come again, and later starts keep theirs")
    func aDamagedFileIsReplaced() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        try own.write(Data(String(repeating: "not a database at all ", count: 100).utf8), to: "Catalog/catalog.sqlite")
        let folder = own.file("Catalog")
        let store = try await CatalogRowStore.open(in: folder)
        try await store.replace(.gutenberg, items: [Self.item("gut:1")], atMs: 1)
        let again = try await CatalogRowStore.open(in: folder).rows()
        #expect(again[.gutenberg]?.map(\.id) == ["gut:1"], "a whole file was replaced as well")
    }

    enum Damage: CaseIterable { case schema, page }

    /// The file opens, or says its schema is broken in words of its own:
    /// either way no row of it can be read or replaced any more.
    @Test("a file with a broken schema or a broken page is replaced at the next start", arguments: Damage.allCases)
    func aFileDamagedInsideIsReplaced(damage: Damage) async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let folder = own.file("Catalog"), file = folder.appendingPathComponent("catalog.sqlite")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await {
            let connection = try SQLiteConnection(path: file.path)
            let store = try await CatalogRowStore(connection: connection)
            for key in CatalogRowStore.Key.allCases {
                try await store.replace(key, items: (0..<200).map { Self.item("gut:\($0)") }, atMs: 1)
            }
            _ = try await connection.checkpoint()
        }()
        var bytes = try Data(contentsOf: file)
        switch damage {
        case .schema:
            let word = try #require(bytes.range(of: Data("CREATE TABLE catalog_row ".utf8)))
            bytes.replaceSubrange(word, with: Data("CREATE TABEL catalog_row ".utf8))
        case .page:
            // Every page behind the first ones, which hold the schema.
            let size = Int(bytes[16]) << 8 | Int(bytes[17])
            let start = 12 * size
            try #require(bytes.count > start + size, "the precondition: the rows fill pages of their own")
            bytes.replaceSubrange(start..., with: Data(repeating: 0xEE, count: bytes.count - start))
        }
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + suffix) }
        try bytes.write(to: file)

        let store = try await CatalogRowStore.open(in: folder)
        for key in CatalogRowStore.Key.allCases { try await store.replace(key, items: [Self.item("gut:1")], atMs: 2) }
        #expect(try await store.rows().count == CatalogRowStore.Key.allCases.count)
    }
}
#endif
