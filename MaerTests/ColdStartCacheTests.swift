// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Cold-start regression: cache-first render, spinner only without a
/// cache, stored-library fast path with fallback when the library vanished.
@MainActor
@Suite(.ownStores)
struct ColdStartCacheTests {

    private func item(_ id: String, title: String = "T") -> LibraryItem {
        LibraryItem(
            id: id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: title, authorName: nil, narratorName: nil,
                                              seriesName: nil, genres: nil, publishedYear: nil,
                                              description: nil),
                duration: 100, chapters: nil, tracks: nil
            ),
            addedAt: 1
        )
    }

    /// A database file of the case's own, in a folder of its own.
    private func tempDatabase() throws -> (folder: URL, database: MaerDatabase) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("maer-coldstart-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (dir, MaerDatabase(path: dir.appendingPathComponent("maer.sqlite").path))
    }

    /// The cache as the rows hold it after an earlier run.
    private func writeCache(_ database: MaerDatabase, items: [LibraryItem],
                            progress: [String: BookProgress] = [:]) async throws {
        let rows = try await LibraryRowStore(connection: try database.connection())
        _ = try await rows.replaceAll(LibraryDiskCache(items: items, progress: progress))
    }

    // MARK: - Cache-first

    @Test("Cache-first renders the FULL last state immediately, without offline banner")
    func cacheFirstRendersImmediately() async throws {
        let home = try tempDatabase()
        defer { try? FileManager.default.removeItem(at: home.folder) }
        try await writeCache(home.database,
                             items: [item("b1"), item("b2")],
                             progress: ["b1": BookProgress(fraction: 0.4, isFinished: false, lastUpdate: 1)])

        let provider = MockProvider()
        let vm = LibraryViewModel(provider: provider, database: home.database)
        await vm.showCachedLibraryIfAvailable()

        #expect(vm.entries.map(\.id).contains("b1"))
        #expect(vm.entries.map(\.id).contains("b2"))
        #expect(vm.entries.first(where: { $0.id == "b1" })?.progress?.fraction == 0.4)
        #expect(!vm.isShowingOfflineCache, "cache at start is not an offline state")
        #expect(!vm.isLoading)
        #expect(provider.asked.isEmpty, "the cached render asked the server: \(provider.asked)")
    }

    @Test("No cache → no render (spinner path of the first install)")
    func noCacheIsANoop() async throws {
        let home = try tempDatabase()   // rows never written
        defer { try? FileManager.default.removeItem(at: home.folder) }
        let vm = LibraryViewModel(provider: MockProvider(), database: home.database)
        await vm.showCachedLibraryIfAvailable()
        #expect(vm.entries.isEmpty)
    }

    @Test("Network load after the cache render replaces the stale state silently")
    func networkReplacesCache() async throws {
        let home = try tempDatabase()
        defer { try? FileManager.default.removeItem(at: home.folder) }
        try await writeCache(home.database, items: [item("stale")])

        let provider = MockProvider()
        provider.items = [item("fresh")]
        let vm = LibraryViewModel(provider: provider, database: home.database)

        await vm.showCachedLibraryIfAvailable()
        #expect(vm.entries.map(\.id).contains("stale"))

        await vm.loadLibrary()
        #expect(vm.entries.map(\.id).contains("fresh"))
        #expect(!vm.entries.map(\.id).contains("stale"))
    }

    /// A load runs to its end while the cached render reads the disk (CarPlay
    /// at a cold start): the disk state does not lie down over the fresh one.
    @Test("a load during the cache read: the disk state does not lie over the fresh one")
    func aLoadDuringTheCachedReadWins() async throws {
        let home = try tempDatabase()
        defer { try? FileManager.default.removeItem(at: home.folder) }
        try await writeCache(home.database, items: [item("stale")])
        let provider = MockProvider()
        provider.items = [item("fresh")]
        let vm = LibraryViewModel(provider: provider, database: home.database)
        var loaded = false
        vm.testBeforeCachedApply = {
            await vm.loadLibrary()
            loaded = true
        }
        await vm.showCachedLibraryIfAvailable()
        #expect(loaded, "the precondition: the load ran inside the cached render's window")
        #expect(vm.entries.map(\.id).contains("fresh"))
        #expect(!vm.entries.map(\.id).contains("stale"), "the disk state lay down over the fresh one")
    }

    /// The same with a load that found an empty library: `entries` stays
    /// empty, so a second look at it alone would let the disk state through.
    @Test("a load with an empty library during the cache read: the disk state stays down then too")
    func anEmptyLoadDuringTheCachedReadWinsToo() async throws {
        let home = try tempDatabase()
        defer { try? FileManager.default.removeItem(at: home.folder) }
        try await writeCache(home.database, items: [item("stale")])
        let provider = MockProvider()
        provider.items = []
        let vm = LibraryViewModel(provider: provider, database: home.database)
        var loaded = false
        vm.testBeforeCachedApply = {
            await vm.loadLibrary()
            loaded = true
        }
        await vm.showCachedLibraryIfAvailable()
        #expect(loaded, "the precondition: the load ran inside the cached render's window")
        #expect(vm.entries.isEmpty, "the precondition: the load found nothing")
        #expect(!vm.entries.map(\.id).contains("stale"), "the disk state lay down over an empty fresh library")
    }

    /// A load that began before the cached render and ends after it (a
    /// CarPlay cold start, then the phone): counted before the cached render
    /// looked, it finds an empty library, and the disk state does not lie
    /// down in between.
    @Test("a load that began before the cache path and ends after it: the disk state does not lie down")
    func aLoadBegunBeforeTheCachedRenderWins() async throws {
        let home = try tempDatabase()
        defer { try? FileManager.default.removeItem(at: home.folder) }
        try await writeCache(home.database, items: [item("stale")])
        let provider = MockProvider()
        provider.items = []
        let vm = LibraryViewModel(provider: provider, database: home.database)
        var renderedInside = false
        var staleInside = true
        vm.testAfterLoadBegan = {
            vm.testAfterLoadBegan = nil
            await vm.showCachedLibraryIfAvailable()
            renderedInside = true
            staleInside = vm.entries.map(\.id).contains("stale")
        }
        await vm.loadLibrary()
        #expect(renderedInside, "the precondition: the cached render ran inside the load")
        #expect(!staleInside, "the disk state lay down while a load that began before was still running")
        #expect(vm.entries.isEmpty, "the precondition: the load found nothing")
    }

    /// A load ran to its end before the cached render and found an empty
    /// library: `entries` is empty and no load is in flight, and still the
    /// disk state does not lie down; the load brought its own fallback.
    @Test("a load that ran fully before the cache path and found it empty: the disk state does not lie down")
    func anEmptyLoadBeforeTheCachedRenderWins() async throws {
        let home = try tempDatabase()
        defer { try? FileManager.default.removeItem(at: home.folder) }
        try await writeCache(home.database, items: [item("stale")])
        let provider = MockProvider()
        provider.items = []
        let vm = LibraryViewModel(provider: provider, database: home.database)
        await vm.loadLibrary()
        #expect(vm.entries.isEmpty, "the precondition: the load found nothing")
        await vm.showCachedLibraryIfAvailable()
        #expect(!vm.entries.map(\.id).contains("stale"), "the disk state lay down after a finished load")
    }

    /// A load without an available source (switched off) brings no fallback
    /// to the cache: it rebuilds empty and counts as a load, so the cached
    /// render after it shows nothing.
    @Test("a load without an available source falls to empty, afterwards the cache path shows nothing")
    func aLoadWithoutAnAvailableSourceLeavesTheLibraryEmpty() async throws {
        let home = try tempDatabase()
        defer { try? FileManager.default.removeItem(at: home.folder) }
        try await writeCache(home.database, items: [item("stale")])
        let provider = MockProvider()
        provider.items = [item("fresh")]
        provider.available = false
        let vm = LibraryViewModel(provider: provider, database: home.database)
        await vm.loadLibrary()
        #expect(!vm.entries.map(\.id).contains("fresh"), "a source that is switched off showed its book")
        #expect(provider.asked.isEmpty, "a source that is switched off was asked: \(provider.asked)")
        await vm.showCachedLibraryIfAvailable()
        #expect(vm.entries.isEmpty, "a load without a source fell back to the cache: \(vm.entries.map(\.id))")
    }

    /// A load while the source's access could not be read yet is no load:
    /// the cached render still lays its state down, and a load once the
    /// access reads replaces it.
    @Test("a load with access not yet readable does not count, the cache path then shows the state")
    func aLoadWithAnUnknownAccessDoesNotCount() async throws {
        let home = try tempDatabase()
        defer { try? FileManager.default.removeItem(at: home.folder) }
        try await writeCache(home.database, items: [item("stale")])
        let provider = MockProvider()
        provider.items = [item("fresh")]
        provider.available = false
        provider.unknownAccess = true
        let vm = LibraryViewModel(provider: provider, database: home.database)
        await vm.loadLibrary()
        #expect(!vm.entries.map(\.id).contains("fresh"), "a source without its access showed a book")
        #expect(provider.asked.isEmpty, "a source whose access does not read was asked: \(provider.asked)")
        await vm.showCachedLibraryIfAvailable()
        #expect(vm.entries.map(\.id).contains("stale"), "a load before the access read counted: \(vm.entries.map(\.id))")

        provider.available = true
        provider.unknownAccess = false
        await vm.loadLibrary()
        #expect(vm.entries.map(\.id).contains("fresh"), "the load after the access read: \(vm.entries.map(\.id))")
    }

    // MARK: - Stored library id

    /// Two libraries, of which the chosen one is not the first, and a list of
    /// libraries that does not arrive: only the way straight to the chosen
    /// one shows its book.
    @Test("a stored library loads directly, without waiting for the list of libraries")
    func storedIdFastPath() async throws {
        let provider = MockProvider()
        provider.itemsByLibrary = ["a-first": [item("other")], "chosen": [item("x")]]
        provider.failLibraries = true
        AppStorageKeys.set("chosen", for: AppStorageKeys.selectedLibraryId)
        let vm = LibraryViewModel(provider: provider, database: MaerDatabase(path: ":memory:"))
        await vm.loadLibrary()
        let shown = vm.entries.map(\.id)
        #expect(shown.contains("x") && !shown.contains("other"), "shown: \(shown), asked: \(provider.asked)")
        #expect(vm.errorMessage == nil)
    }

    @Test("a stored library the server no longer has falls back to one it has")
    func vanishedStoredIdFallsBack() async throws {
        let provider = MockProvider()
        provider.itemsByLibrary = ["mock-lib": [item("y")]]
        AppStorageKeys.set("gone-lib", for: AppStorageKeys.selectedLibraryId)
        let vm = LibraryViewModel(provider: provider, database: MaerDatabase(path: ":memory:"))
        await vm.loadLibrary()
        #expect(provider.asked.contains("page 0 gone-lib"), "the precondition: the stored library was asked first: \(provider.asked)")
        #expect(vm.entries.map(\.id).contains("y"), "must fall back to the existing library")
        #expect(vm.errorMessage == nil)
    }

    /// The rows are an image of the servers. After a start that could not
    /// read them, a write reads them first, so a title the fetch no longer
    /// has leaves the rows instead of staying under a base nobody knew.
    @Test("Library after a failed start: a write reads first, a title the server no longer has falls")
    func aWriteAfterAFailedStartReadsFirst() async throws {
        let home = try tempDatabase()
        defer { try? FileManager.default.removeItem(at: home.folder) }
        let connection = try home.database.connection()
        try await connection.execute("CREATE TABLE library_item (other TEXT)")
        try await connection.execute("INSERT INTO library_item (other) VALUES ('x')")
        _ = try await connection.checkpoint()
        let vm = LibraryViewModel(provider: MockProvider(), database: home.database)
        await vm.showCachedLibraryIfAvailable()
        #expect(vm.entries.isEmpty, "the precondition: the start read nothing")

        try await connection.execute("DROP TABLE library_item")
        try await writeCache(home.database, items: [item("stale"), item("kept")])
        vm.entries = [LibraryEntry(item: item("kept"), progress: nil), LibraryEntry(item: item("fresh"), progress: nil)]
        vm._testPersistCache()
        await vm._testAwaitCacheWrite()

        let rows = try await LibraryRowStore(connection: connection)
        let ids = try #require(try await rows.loadAllCounted().cache).items.map(\.id).sorted()
        #expect(ids == ["fresh", "kept"], "rows: \(ids)")
    }

    // MARK: - The first answer after a start and the cache of another account

    /// A cold start with the disk cache of an earlier run in place, a book
    /// in Up Next, and a first answer that names the book finished. `held`
    /// is the book's place in the set kept across starts: there for the
    /// same account, empty after a switch forgot it.
    private func coldStart(heldBefore: Bool) async throws -> (queue: PlayQueue, book: String) {
        let home = try tempDatabase()
        defer { try? FileManager.default.removeItem(at: home.folder) }
        let book = "held-cache-\(UUID().uuidString.prefix(8))"
        try await writeCache(home.database, items: [item(book)],
                             progress: [book: BookProgress(fraction: 0.4, isFinished: false, lastUpdate: 1)])
        if heldBefore {
            let earlier = HeldUnfinished(database: home.database, kind: .books)
            _ = earlier.adopt(before: [:], after: [book: BookProgress(fraction: 0.4, isFinished: false, lastUpdate: 1)])
            await earlier.awaitPendingWrites()
        }
        let queue = PlayQueue(isPlayable: { _ in true })
        queue.playLast(book)
        let provider = MockProvider()
        provider.items = [item(book)]
        provider.progress = [book: BookProgress(fraction: 1, isFinished: true, lastUpdate: 2)]
        let vm = LibraryViewModel(provider: provider, database: home.database, upNext: queue,
                                  heldUnfinished: HeldUnfinished(database: home.database, kind: .books))
        await vm.showCachedLibraryIfAvailable()
        try #require(vm.entries.map(\.id).contains(book), "the precondition: the cache was rendered")
        await vm.loadLibrary()
        return (queue, book)
    }

    @Test("after a switch of account and a cold start, the first answer does not compare with the cache of the former account")
    func theCacheOfAnotherAccountIsNoBaseline() async throws {
        let start = try await coldStart(heldBefore: false)
        #expect(start.queue.contains(start.book),
                "a book the new account finished left Up Next by the cache of the former one")
    }

    @Test("the same account after a cold start: the first answer takes out a book its kept set held unfinished")
    func theSameAccountStillTakesOut() async throws {
        let start = try await coldStart(heldBefore: true)
        #expect(!start.queue.contains(start.book), "the kept set of the same account no longer decides")
    }
}
#endif
