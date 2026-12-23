// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A Gutenberg title names its author and genres as a person reads them,
/// not in the record's catalogue form, at every way in.
struct GutenbergNamesTests {
    @Test("the author appears as first name last name, without life dates")
    func theAuthorReadsAsAName() {
        #expect(FreeCatalog.gutenbergAuthor("Swift, Jonathan, 1667-1745") == "Jonathan Swift")
        #expect(FreeCatalog.gutenbergAuthor("Swift, Jonathan") == "Jonathan Swift")
        #expect(FreeCatalog.gutenbergAuthor("Doyle, Arthur Conan, 1859-1930") == "Arthur Conan Doyle")
        #expect(FreeCatalog.gutenbergAuthor("Wells, H. G. (Herbert George), 1866-1946") == "H. G. Wells")
        #expect(FreeCatalog.gutenbergAuthor("Scott, Walter, Sir, 1771-1832") == "Sir Walter Scott")
        #expect(FreeCatalog.gutenbergAuthor("Homer, active 8th century B.C.") == "Homer")
        #expect(FreeCatalog.gutenbergAuthor("Anonymous") == "Anonymous")
        #expect(FreeCatalog.gutenbergAuthor(nil) == nil)
        #expect(FreeCatalog.gutenbergAuthor("") == nil)
    }

    @Test("a genre is the main heading of the subject chain, each once")
    func aGenreIsTheChainsMainHeading() {
        #expect(FreeCatalog.gutenbergGenres(["Voyages, Imaginary -- Fiction", "Satire", "Voyages, Imaginary -- Juvenile fiction"])
                == ["Voyages, Imaginary", "Satire"])
        #expect(FreeCatalog.gutenbergGenres([]) == nil)
        #expect(FreeCatalog.gutenbergGenres(nil) == nil)
    }

    /// The subjects of Gulliver's Travels as the kept Gutenberg stock carries
    /// them (`gut:9272`).
    @Test("the real Gulliver chain gives at most three genres, the character drops")
    func theGulliverChainGivesThreeGenresWithoutTheCharacter() {
        let gulliver = ["Fantasy fiction", "Satire", "Travelers -- Fiction",
                        "Gulliver, Lemuel (Fictitious character) -- Fiction",
                        "Voyages, Imaginary -- Early works to 1800"]
        #expect(FreeCatalog.gutenbergGenres(gulliver) == ["Fantasy fiction", "Satire", "Travelers"])
        // The character drops even where it would stand within the limit.
        #expect(FreeCatalog.gutenbergGenres(["Gulliver, Lemuel (Fictitious character) -- Fiction", "Satire"]) == ["Satire"])
        #expect(FreeCatalog.gutenbergGenreLimit == 3)
    }

    @Test("every way a Gutenberg title comes in names author and genres readable: the answer of gutendex, the kept stock, the record of the work", .ownStores)
    @MainActor
    func everyWayInTakesTheRules() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let provider = FreeCatalogProvider(ablage: Ablage(directory: own.url))
        let subjects = ["Satire", "Gulliver, Lemuel (Fictitious character) -- Fiction"]
        let book = try JSONDecoder().decode(GutenbergClient.Book.self, from: Data("""
        {"id":829,"title":"Gulliver's Travels","authors":[{"name":"Swift, Jonathan, 1667-1745"}],"languages":["en"],
        "formats":{"audio/mpeg":"https://www.gutenberg.org/files/829/829-m/829-m-001.mp3"},"subjects":["Satire","Gulliver, Lemuel (Fictitious character) -- Fiction"]}
        """.utf8))
        let live = try #require(provider.remember(gutenberg: book))
        #expect(live.author == "Jonathan Swift" && live.media?.metadata?.genres == ["Satire"], "gutendex: \(live)")
        let kept = try #require(provider.remember(popular: ArchivePopularDoc(
            identifier: "gut:9272", title: ArchiveStringList(["Gulliver's Travels"]), creator: ArchiveStringList(["Swift, Jonathan, 1667-1745"]),
            downloads: nil, runtime: nil, licenseurl: nil, year: nil, subject: ArchiveStringList(subjects))))
        #expect(kept.author == "Jonathan Swift" && kept.media?.metadata?.genres == ["Satire"], "the stock: \(kept)")
        // The record alone, as on a cold start: no tile named the author.
        let kept5884 = OwnDefaults()
        defer { kept5884.remove() }
        let detail = try await provider.gutenbergDetail(
            itemId: "gut:5884", works: GutenbergWorks(wire: GutenbergWitness.wire5884().wire, suiteName: kept5884.suite))
        #expect(detail.media.metadata?.authorName == "Donald E. Keyhoe", "the record: \(String(describing: detail.media.metadata?.authorName))")
    }

    /// A title as it was stored before the rules, raw.
    private static func raw<Value: Decodable>(_ type: Value.Type, _ json: String) throws -> Value {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }
    private static let rawMeta = #"{"title":"Gulliver's Travels","authorName":"Swift, Jonathan, 1667-1745","genres":["Satire","Gulliver, Lemuel (Fictitious character) -- Fiction"]}"#

    @Test("a Gutenberg title the catalogue kept before the rules reads readable at the next start")
    @MainActor
    func aKeptTitleReadsReadable() throws {
        let own = try OwnFolder()
        defer { own.remove() }
        try own.write(Data(#"[{"id":"gut:9272","media":{"metadata":\#(Self.rawMeta),"duration":40000},"addedAt":null}]"#.utf8),
                      to: FreeCatalogProvider.keptDocument)
        let item = try #require(FreeCatalogProvider(ablage: Ablage(directory: own.url)).libraryItem(forId: "gut:9272"))
        #expect(item.author == "Jonathan Swift" && item.media?.metadata?.genres == ["Satire"], "\(item)")
    }

    @Test("a Gutenberg title downloaded before the rules reads readable at the next start")
    @MainActor
    func aDownloadedTitleReadsReadable() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let detail = try Self.raw(LibraryItemDetail.self, #"{"id":"gut:9272","media":{"metadata":\#(Self.rawMeta),"duration":40000},"userMediaProgress":null}"#)
        let database = own.database()
        let rows = try await KeyedRowStore<LibraryItemDetail>(connection: try database.connection(), table: .downloadMeta)
        try await rows.replaceAll(["gut:9272": detail])
        let read = try #require(DownloadManager(documents: own.url, database: database).loadCachedDetail(forItemId: "gut:9272"))
        #expect(read.media.metadata?.authorName == "Jonathan Swift" && read.media.metadata?.genres == ["Satire"], "\(read)")
    }

    @Test("a hearing of a Gutenberg title written before the rules reads readable at the next start", .ownStores)
    @MainActor
    func aHearingReadsReadable() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let database = own.database()
        let rows = try await KeyedRowStore<ListenHistory.Entry>(connection: try database.connection(), table: .listenHistory)
        try await rows.replaceAll(["gut:9272": .init(id: "gut:9272", family: .book, title: "G", subtitle: "Swift, Jonathan, 1667-1745", heardAt: 1_760_000_000_000)])
        #expect(ListenHistory(database: database, identity: { nil }).history(.book).map(\.subtitle) == ["Jonathan Swift"])
        let offMain = await ListenHistory(database: database, identity: { nil }).historyOffMain(.book)
        #expect(offMain.map(\.subtitle) == ["Jonathan Swift"], "the page's read off the main thread")
    }

    @Test("a hearing that only a later write could read reads readable as well", .ownStores)
    @MainActor
    func aHearingReadLateReadsReadable() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let database = try await PlantedStores.unreadableDatabase(["listen_history"], at: own.file("maer.sqlite").path)
        let history = ListenHistory(database: database, identity: { nil })
        #expect(history.history(.book).isEmpty)
        #expect(history.rowsUnread, "the precondition: the start did not read the rows")
        let connection = try database.connection()
        try await connection.execute("DROP TABLE listen_history")
        let rows = try await KeyedRowStore<ListenHistory.Entry>(connection: connection, table: .listenHistory)
        try await rows.replaceAll(["gut:9272": .init(id: "gut:9272", family: .book, title: "G", subtitle: "Swift, Jonathan, 1667-1745", heardAt: 1_760_000_000_000)])
        history.noteHeard(id: "lva:x", family: .book, title: "X", subtitle: "Y", at: 1_770_000_000_000)
        await history.awaitPendingWrites()
        #expect(history.entries["gut:9272"]?.subtitle == "Jonathan Swift")
    }

    @Test("a download whose mark only a later write could read reads readable as well", .ownStores)
    @MainActor
    func aDownloadReadLateReadsReadable() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let detail = try Self.raw(LibraryItemDetail.self, #"{"id":"gut:9272","media":{"metadata":\#(Self.rawMeta),"duration":40000},"userMediaProgress":null}"#)
        let database = try await PlantedStores.unreadableDatabase(["download_meta"], at: own.file("maer.sqlite").path)
        let downloads = DownloadManager(documents: own.url, database: database)
        #expect(downloads.loadCachedDetail(forItemId: "gut:9272") == nil, "the precondition: the start did not read the rows")
        let connection = try database.connection()
        try await connection.execute("DROP TABLE download_meta")
        let rows = try await KeyedRowStore<LibraryItemDetail>(connection: connection, table: .downloadMeta)
        try await rows.replaceAll(["gut:9272": detail])
        // Any write reads first what the start could not.
        downloads.deleteDownload(itemId: "lva:x")
        await downloads.awaitPendingWrites()
        let read = try #require(downloads.loadCachedDetail(forItemId: "gut:9272"))
        #expect(read.media.metadata?.authorName == "Jonathan Swift" && read.media.metadata?.genres == ["Satire"], "\(read)")
    }

    @Test("an entry of a playlist with a Gutenberg title written before the rules reads readable")
    @MainActor
    func aPlaylistEntryReadsReadable() {
        let list = MaerPlaylists.Playlist(id: "p", name: "P", updatedAt: 1, itemIds: ["gut:9272"],
                                          snapshots: ["gut:9272": CarriedItem(id: "gut:9272", title: "G", subtitle: "Swift, Jonathan, 1667-1745")])
        #expect(list.carried(for: "gut:9272")?.subtitle == "Jonathan Swift")
    }

    @Test("Download, history and carried title read legibly")
    func theOtherStoredFormsReadReadable() throws {
        let stored = """
        {"id":"gut:9272","media":{"metadata":{"title":"Gulliver's Travels","authorName":"Swift, Jonathan, 1667-1745",
        "genres":["Satire","Gulliver, Lemuel (Fictitious character) -- Fiction"]},"duration":40000},
        "userMediaProgress":null}
        """
        let detail = FreeCatalog.gutenbergReadable(try JSONDecoder().decode(LibraryItemDetail.self, from: Data(stored.utf8)))
        #expect(detail.media.metadata?.authorName == "Jonathan Swift" && detail.media.metadata?.genres == ["Satire"])
        #expect(detail.media.duration == 40000)
        let carried = FreeCatalog.gutenbergReadable(CarriedItem(id: "gut:9272", title: "Gulliver's Travels",
                                                                subtitle: "Swift, Jonathan, 1667-1745"))
        #expect(carried.subtitle == "Jonathan Swift" && carried.title == "Gulliver's Travels")
        #expect(SyncCarried.stub(itemId: "gut:9272", carried: CarriedItem(id: "gut:9272", title: "G",
                                                                           subtitle: "Swift, Jonathan, 1667-1745"))
                    .media?.metadata?.authorName == "Jonathan Swift")
        let entry = ListenHistory.readable(ListenHistory.Entry(id: "gut:9272", family: .book, title: "G",
                                                              subtitle: "Swift, Jonathan, 1667-1745", heardAt: 1))
        #expect(entry.subtitle == "Jonathan Swift")
        // Another title keeps its words.
        let other = ListenHistory.Entry(id: "lva:x", family: .book, title: "G", subtitle: "Swift, Jonathan", heardAt: 1)
        #expect(ListenHistory.readable(other) == other)
    }

    @Test("a Gutenberg title stored before the rules reads legibly")
    func aTitleKeptBeforeTheRulesReadsReadable() throws {
        // The record as the kept stock held it before the rules existed.
        let stored = """
        {"id":"gut:9272","media":{"metadata":{"title":"Gulliver's Travels","authorName":"Swift, Jonathan, 1667-1745",
        "genres":["Fantasy fiction","Satire","Travelers -- Fiction","Gulliver, Lemuel (Fictitious character) -- Fiction"]},
        "duration":40000},"addedAt":null}
        """
        let item = try JSONDecoder().decode(LibraryItem.self, from: Data(stored.utf8))
        let read = FreeCatalog.gutenbergReadable(item)
        #expect(read.media?.metadata?.authorName == "Jonathan Swift")
        #expect(read.media?.metadata?.genres == ["Fantasy fiction", "Satire", "Travelers"])
        #expect(read.media?.duration == 40000 && read.media?.metadata?.title == "Gulliver's Travels")
        // Read again, it stays as it is; any other title passes unchanged.
        #expect(FreeCatalog.gutenbergReadable(read) == read)
        let other = LibraryItem(id: "lva:x", media: item.media, addedAt: nil)
        #expect(FreeCatalog.gutenbergReadable(other) == other)
    }

    @Test("a Gutenberg audiobook is never an album: the player leads to the book page, the series shows a work")
    func aGutenbergBookIsNeverAnAlbum() throws {
        // Even a title once marked as started in album form stays a reading.
        for form in [ProgressMark.StartedForm?.none, .album] {
            guard case .catalogBook(let id) = PlayerSourceTargets.catalogPage("gut:9272", markedForm: form) else {
                Issue.record("a Gutenberg title leads to the album page"); continue
            }
            #expect(id == "gut:9272")
        }
        let song = CatalogSongID.make(album: "lva:MIXG032", index: 0)
        guard case .catalogAlbum(let release) = PlayerSourceTargets.catalogPage(song, markedForm: nil) else {
            Issue.record("a catalogue song does not lead to its release"); return
        }
        #expect(release == "lva:MIXG032")
        guard case .catalogAlbum = PlayerSourceTargets.catalogPage("jam:991", markedForm: nil) else {
            Issue.record("a Jamendo title does not lead to its album"); return
        }
    }

    @Test("the page of a Gutenberg title is a work's in every form and by every route, an item of the archive is what it says")
    @MainActor
    func theSeriesPageShowsAWork() {
        for form in [ArchiveItemForm?.none, .work, .album] {
            #expect(ArchiveSeriesPage.flavor(itemId: "gut:9272", form: form, route: .album) == .series, "\(String(describing: form))")
        }
        let item = FreeCatalog.archivePrefix + "x"
        #expect(ArchiveSeriesPage.flavor(itemId: item, form: .album, route: .series) == .album)
        #expect(ArchiveSeriesPage.flavor(itemId: item, form: .work, route: .album) == .series)
        #expect(ArchiveSeriesPage.flavor(itemId: item, form: nil, route: .album) == .album)
        #expect(ArchiveSeriesPage.flavor(itemId: item, form: nil, route: .series) == .series)
    }

    @Test("a catalog title in Continue Listening opens its page, not an episode page")
    @MainActor
    func aCatalogTitleOpensItsOwnPage() {
        let facts = CatalogFacts.empty
        #expect(facts.page(of: "gut:9272") == .catalogBook(itemId: "gut:9272"))
        let song = CatalogSongID.make(album: "lva:MIXG032", index: 0)
        #expect(facts.page(of: song) == .series(itemId: "lva:MIXG032"))
        // An episode keeps its episode page.
        #expect(facts.page(of: "rss:episode-1") == nil)
    }
}
#endif
