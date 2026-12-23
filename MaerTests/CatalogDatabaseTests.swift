// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// The catalogue rows live in their own database: shown at start without a
/// network, replaced only whole, kept through a failure or a cancel, and
/// fetched in parallel.
@MainActor
@Suite(.ownCatalog)
struct CatalogDatabaseTests {
    static func item(_ id: String, title: String = "T") -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(metadata: LibraryItemMetadata(title: title, authorName: nil, narratorName: nil, seriesName: nil, genres: nil, publishedYear: nil, description: nil), duration: nil,
                                                    chapters: nil, tracks: nil),
                    addedAt: nil)
    }

    /// Answers a question of a row only once every row has asked its own.
    nonisolated final class Together: Sendable {
        private let asked = Mutex<Set<String>>([])
        private let count: Int
        init(_ count: Int) { self.count = count }
        func answer<T: Sendable>(_ value: T, to question: String) async -> T {
            asked.withLock { _ = $0.insert(question) }
            await eventually("\(question): \(count) rows asked at once") { asked.withLock { $0.count } == count }
            return value
        }
    }

    static func memoryStore() async throws -> (CatalogRowStore, SQLiteConnection) {
        let connection = try SQLiteConnection(path: ":memory:")
        return (try await CatalogRowStore(connection: connection), connection)
    }

    @Test("the catalogue family is version two, and a second start creates nothing twice")
    func family() async throws {
        let (_, connection) = try await Self.memoryStore()
        _ = try await CatalogRowStore(connection: connection)
        #expect(try await connection.schemaVersion(of: CatalogRowStore.family) == 2)
        let tables = try await connection.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name LIKE 'catalog_%' ORDER BY name")
        #expect(tables.compactMap { $0["name"]?.string } == ["catalog_index", "catalog_quelle", "catalog_reihe", "catalog_row"])
    }

    @Test("a file of version one opens as version two, and its rows stand")
    func versionOneStillReads() async throws {
        let connection = try SQLiteConnection(path: ":memory:")
        try await connection.execute("CREATE TABLE catalog_row (reihe TEXT NOT NULL, ordnung INTEGER NOT NULL, id TEXT NOT NULL, inhalt BLOB NOT NULL, PRIMARY KEY (reihe, ordnung))")
        try await connection.execute("CREATE TABLE catalog_reihe (reihe TEXT PRIMARY KEY, geholt REAL, fehler TEXT, fehler_am REAL)")
        try await connection.setSchemaVersion(1, of: CatalogRowStore.family)
        try await connection.run("INSERT INTO catalog_row (reihe, ordnung, id, inhalt) VALUES (?, ?, ?, ?)",
                                 [.text("classical"), .integer(0), .text("lva:a"), .blob(try JSONEncoder().encode(Self.item("lva:a")))])
        let store = try await CatalogRowStore(connection: connection)
        #expect(try await connection.schemaVersion(of: CatalogRowStore.family) == 2)
        #expect(try await store.rows()[.classical]?.map(\.id) == ["lva:a"])
    }

    @Test("a row is replaced whole, in its order")
    func replaceWhole() async throws {
        let (store, _) = try await Self.memoryStore()
        try await store.replace(.classical, items: [Self.item("lva:a"), Self.item("lva:b")], atMs: 1)
        #expect(try await store.rows()[.classical]?.map(\.id) == ["lva:a", "lva:b"])
        try await store.replace(.classical, items: [Self.item("lva:c")], atMs: 2)
        #expect(try await store.rows()[.classical]?.map(\.id) == ["lva:c"])
        #expect(try await store.rows()[.classical]?.first?.title == "T", "the tile lost its content")
    }

    @Test("a failure is noted and the row stays")
    func failureKeeps() async throws {
        let (store, _) = try await Self.memoryStore()
        try await store.replace(.gutenberg, items: [Self.item("gut:1")], atMs: 1)
        try await store.noteFailure(.gutenberg, reason: "offline", atMs: 2)
        #expect(try await store.rows()[.gutenberg]?.map(\.id) == ["gut:1"])
        #expect(try await store.failures()[.gutenberg] == "offline")
    }

    @Test("a row whose writing breaks off in the middle stands as it was")
    func aBrokenWriteLeavesTheRow() async throws {
        let (store, connection) = try await Self.memoryStore()
        try await store.replace(.classical, items: [Self.item("lva:a"), Self.item("lva:b")], atMs: 1)
        try await connection.execute("""
            CREATE TRIGGER refuses BEFORE INSERT ON catalog_row WHEN NEW.id = 'lva:refused'
            BEGIN SELECT RAISE(ABORT, 'refused'); END
            """)
        await #expect(throws: (any Error).self) {
            try await store.replace(.classical, items: [Self.item("lva:c"), Self.item("lva:refused")], atMs: 2)
        }
        #expect(try await store.rows()[.classical]?.map(\.id) == ["lva:a", "lva:b"], "half a row stands")
    }

    @Test("a failed, a cancelled and a switched-off row: the first two keep the last state, the third is empty")
    func keep() {
        var previous = FreeCatalogLoader.Rows()
        previous.classical = [Self.item("lva:a")]
        previous.netlabels = [Self.item("lva:n")]
        previous.musopen = [Self.item("mso:1")]
        var loaded = FreeCatalogLoader.Rows()
        loaded.problems[.classical] = "offline"
        let merged = CatalogRowKeep.merge(previous: previous, loaded: loaded, enabled: [.classical, .netlabels])
        #expect(merged.classical.map(\.id) == ["lva:a"], "a failure emptied the row")
        #expect(merged.problems[.classical] == "offline")
        #expect(merged.netlabels.map(\.id) == ["lva:n"], "a cancel emptied the row")
        #expect(merged.musopen.isEmpty, "a switched-off row still shows")
    }

    @Test("Jamendo never goes into the database: its terms forbid keeping")
    func noJamendo() {
        var rows = FreeCatalogLoader.Rows()
        rows.freeMusic = [Self.item("jam:1")]
        rows.classical = [Self.item("lva:a")]
        let written = CatalogRowKeep.written(rows)
        #expect(written[.classical]?.map(\.id) == ["lva:a"])
        #expect(!written.values.joined().contains { $0.id.hasPrefix(FreeCatalog.jamendoPrefix) })
        #expect(!CatalogRowStore.Key.allCases.contains { $0.rawValue.contains("jamendo") || $0.rawValue.contains("free") })
    }

    @Test("cold start without a network: the rows of the database show, no fetch runs")
    func coldStartOffline() async throws {
        let (rowStore, _) = try await Self.memoryStore()
        try await rowStore.replace(.classical, items: [Self.item("lva:a")], atMs: 1)
        try await rowStore.replace(.gutenberg, items: [Self.item("gut:1")], atMs: 1)
        let store = FreeCatalogStore(rowStore: { rowStore }, online: { false },
                                     loadRows: { Issue.record("a fetch ran offline"); return FreeCatalogLoader.Rows() },
                                     loadSources: { _ in Issue.record("a fetch ran offline"); return CatalogSourceLoader.SourceRows() },
                                     enabledRows: { [.classical] })
        await store.restore()
        #expect(store.storedRows.classical.map(\.id) == ["lva:a"])
        #expect(store.storedSourceRows.gutenberg.map(\.id) == ["gut:1"])
        _ = store.rows
        _ = store.sourceRows
        await store.ensureLoaded()
        await store.ensureSourcesLoaded()
        // A load the readings started would run before this task does.
        await Task { @MainActor in }.value
        #expect(store.storedRows.classical.map(\.id) == ["lva:a"])
    }

    @Test("a fetch that fails keeps the rows of the database and notes the failure; one that succeeds writes them")
    func fetchKeepsAndWrites() async throws {
        let (rowStore, _) = try await Self.memoryStore()
        try await rowStore.replace(.classical, items: [Self.item("lva:a")], atMs: 1)
        try await rowStore.replace(.gutenberg, items: [Self.item("gut:1")], atMs: 1)
        var failing = FreeCatalogLoader.Rows()
        failing.problems[.classical] = "offline"
        failing.netlabels = [Self.item("lva:n")]
        var sources = CatalogSourceLoader.SourceRows()
        sources.failures[.gutenberg] = "offline"
        sources.oldTimeRadio = [Self.item("lva:o")]
        let answer = sources
        let store = FreeCatalogStore(rowStore: { rowStore }, online: { true },
                                     loadRows: { failing }, loadSources: { _ in answer },
                                     enabledRows: { [.classical, .netlabels] })
        await store.restore()
        await store.ensureLoaded()
        await store.ensureSourcesLoaded()
        #expect(store.storedRows.classical.map(\.id) == ["lva:a"], "the failure emptied the row")
        #expect(store.storedSourceRows.gutenberg.map(\.id) == ["gut:1"])
        let kept = try await rowStore.rows()
        #expect(kept[.classical]?.map(\.id) == ["lva:a"])
        #expect(kept[.netlabels]?.map(\.id) == ["lva:n"], "a row that came was not written")
        #expect(kept[.oldTimeRadio]?.map(\.id) == ["lva:o"])
        #expect(try await rowStore.failures()[.classical] == "offline")
        #expect(try await rowStore.failures()[.gutenberg] == "offline")
    }

    @Test("the rows of the start page are fetched in parallel: each of the five is answered once all have asked")
    func parallel() async throws {
        let settings = OwnDefaults()
        defer { settings.remove() }
        let doc = CatalogLoaderWitness.doc
        let rows = Together(5)
        let clients = CatalogClients(
            archive: ArchiveSeam(
                popularLibriVoxByLanguage: { _, _, _, _ in await rows.answer([doc()], to: "books") },
                audiobooksOutsideLibriVox: { _, _, _, u in ([], u) },
                popularOldTimeRadio: { _, _ in [] },
                popularMusic: { area, _, _ in await rows.answer([doc()], to: area.key) },
                popularArchiveMusic: { _, _, _ in [] },
                metadataOnly: { _ in nil },
                liveness: { _ in .alive }),
            jamendo: JamendoSeam(popularTracks: { _, _, _, _ in await rows.answer([CatalogLoaderWitness.track()], to: "jamendo") },
                                 clientId: { "witness" }),
            gutenberg: GutenbergSeam(audiobooks: { _, _ in [] }),
            librivox: LibriVoxSeam(newBooks: { _, _ in [] }, rssFeed: { _ in Data() }),
            musopen: MusopenSeam(row: { _, _ in await rows.answer(MusopenCatalog.Page(), to: "musopen") }))
        var gates = CatalogLoaderWitness.allOn
        gates.musopen = true
        let loaded = await FreeCatalogLoader.load(using: clients, gates: gates, dayStore: settings.defaults)
        #expect(!loaded.discoverBooks.isEmpty && !loaded.classical.isEmpty && !loaded.netlabels.isEmpty && !loaded.freeMusic.isEmpty)
    }

    @Test("never more than four reads at archive.org at once")
    func hostLimit() async {
        let reads = HostReads(limit: 4)
        let counter = Mutex((now: 0, most: 0, done: 0)), knocked = Mutex(0)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<12 {
                group.addTask {
                    knocked.withLock { $0 += 1 }
                    await reads.run {
                        counter.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
                        // The first reads stay until four run at once and
                        // every other one has knocked, so a fifth that is
                        // let in is seen beside them.
                        await eventually("four reads run at once, all have knocked") {
                            counter.withLock { $0.most >= 4 } && knocked.withLock { $0 == 12 }
                        }
                        for _ in 0..<20 { await Task.yield() }
                        counter.withLock { $0.now -= 1; $0.done += 1 }
                    }
                }
            }
        }
        #expect(counter.withLock { $0.most } == 4, "the reads run at once")
        #expect(counter.withLock { $0.done } == 12, "a read was lost")
    }

    @Test("the database lies in its own folder, kept out of the backup")
    func outOfTheBackup() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let folder = own.file("Catalog")
        _ = try await CatalogRowStore.open(in: folder)
        #expect(BackupExclusion.isMarked(folder))
        let directory = try #require(CatalogRowStore.directory)
        #expect(directory != MaerDatabase.url?.deletingLastPathComponent(), "the catalogue shares the folder of the person's data")
    }

    @Test("a missing or broken file gives empty rows and a log line, never a crash")
    func brokenFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("catalog-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let broken = folder.appendingPathComponent("catalog.sqlite")
        try Data("not a database at all, just bytes".utf8).write(to: broken)
        await #expect(throws: (any Error).self) { _ = try await CatalogRowStore.open(file: broken) }
        let store = FreeCatalogStore(rowStore: { try? await CatalogRowStore.open(file: broken) }, online: { false },
                                     loadRows: { FreeCatalogLoader.Rows() }, loadSources: { _ in CatalogSourceLoader.SourceRows() },
                                     enabledRows: { [] })
        await store.restore()
        #expect(store.storedRows.classical.isEmpty && store.storedSourceRows.gutenberg.isEmpty)
        let missing = FreeCatalogStore(rowStore: { nil }, online: { false },
                                       loadRows: { FreeCatalogLoader.Rows() }, loadSources: { _ in CatalogSourceLoader.SourceRows() },
                                       enabledRows: { [] })
        await missing.restore()
        #expect(missing.storedRows.classical.isEmpty)
    }

    @Test("the file itself carries the mark that keeps it out of the backup")
    func fileMarked() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        _ = try await CatalogRowStore.open(in: own.url)
        #expect(BackupExclusion.isMarked(own.file("catalog.sqlite")))
    }

    @Test("the Musopen vectors of the index: the app forms the same rows with the same composer, work, performer, movement and address", .needsTheSources)
    func musopenVectors() throws {
        let root = SourceTree.root.appendingPathComponent("MaerTests/Fixtures/CatalogVectors/musopen")
        // One case is two files beside each other: the answer of Commons
        // and the row the index expects.
        let cases = try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasSuffix("-antwort.json") }.map { String($0.dropLast("-antwort.json".count)) }.sorted()
        #expect(cases.count == 13)
        for name in cases {
            let page = try MusopenCatalog.page(from: Data(contentsOf: root.appendingPathComponent("\(name)-antwort.json")))
            let expected = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("\(name)-erwartet.json"))) as? [String: Any])
            let rows = expected["zeilen"] as? [[String: Any]] ?? []
            let formed = page.recordings.compactMap { recording in
                FreeCatalogProvider.shared.remember(recording: recording).map { (recording, $0) }
            }
            #expect(formed.map(\.1.id) == rows.compactMap { $0["id"] as? String }, "\(name): other rows")
            for ((recording, item), row) in zip(formed, rows) {
                let deep = row["tief"] as? [String: Any] ?? [:]
                let metadata = item.media?.metadata
                #expect(metadata?.authorName == deep["komponist"] as? String, "\(name): another composer")
                #expect(metadata?.title == deep["werk"] as? String, "\(name): another work")
                #expect(metadata?.narratorName == deep["interpret"] as? String, "\(name): another performer")
                #expect(MusopenOrder.movementNumber(metadata?.title ?? "") == deep["satz"] as? Int, "\(name): another movement")
                let address = ((deep["spuren"] as? [[String: Any]])?.first)?["adresse"] as? String
                #expect(recording.audioURL.absoluteString == address, "\(name): another address")
            }
        }
    }

    @Test("rows from the database count as content: the store says so after the restore")
    func keptRowsAreContent() async throws {
        let (rowStore, _) = try await Self.memoryStore()
        try await rowStore.replace(.classical, items: [Self.item("lva:a")], atMs: 1)
        let store = FreeCatalogStore(rowStore: { rowStore }, online: { false },
                                     loadRows: { FreeCatalogLoader.Rows() }, loadSources: { _ in CatalogSourceLoader.SourceRows() },
                                     enabledRows: { [.classical] })
        #expect(!store.hasKeptRows)
        await store.restore()
        #expect(store.hasKeptRows, "the start page waits for a fetch although rows are there")
    }

    /// That Start asks for the kept rows before it waits for a fetch holds
    /// `CatalogRuleFenceTests/keptRowsStandBeforeAFetch`.
    @Test("the kept rows stand while a fetch is still unanswered")
    func startPageDoesNotWait() async throws {
        let (rowStore, _) = try await Self.memoryStore()
        try await rowStore.replace(.classical, items: [Self.item("lva:a")], atMs: 1)
        let (held, hold) = AsyncStream.makeStream(of: Void.self)
        let (began, beginning) = AsyncStream.makeStream(of: Void.self)
        let store = FreeCatalogStore(rowStore: { rowStore }, online: { true },
                                     loadRows: {
                                         beginning.yield(())
                                         for await _ in held {}
                                         return FreeCatalogLoader.Rows()
                                     }, loadSources: { _ in CatalogSourceLoader.SourceRows() },
                                     enabledRows: { [.classical] })
        let fetch = Task { await store.ensureLoaded() }
        var beginnings = began.makeAsyncIterator()
        _ = await beginnings.next()
        await store.restore()
        #expect(store.hasKeptRows, "the kept rows wait for the fetch")
        #expect(store.storedRows.classical.map(\.id) == ["lva:a"])
        hold.finish()
        await fetch.value
    }
}
#endif
