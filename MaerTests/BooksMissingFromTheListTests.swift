// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A book missing from the server's list is no book that is gone: the person
/// may see fewer books, or the server lists them again tomorrow. What a
/// person made with it stays on the device, however whole the list is.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct BooksMissingFromTheListTests {
    typealias Server = ABSServerSwitchTests.Server

    /// One full load of `books`.
    private func load(_ books: [String], database: MaerDatabase) async {
        await LibraryViewModel(provider: Server(books: books), database: database).loadLibrary()
    }

    @Test("a whole list that names only some of the books, or none, takes nothing of the others: place, speed, end heard, jumps, bookmarks and the mark heard stay",
          arguments: [false, true], [1, 0])
    func aShorterListTakesNothing(knewTwoServers: Bool, named: Int) async throws {
        let saved = ABSServerSwitchTests.Saved()
        defer { saved.restore() }
        if knewTwoServers { AppStorageKeys.noteABSSignIn("https://other.example", nowMs: 1) }
        AppStorageKeys.noteABSSignIn("https://one.example", nowMs: 2)
        let database = OwnDatabase.make()
        let tag = UUID().uuidString
        let (listed, unseen, heard) = ("fewer-listed-\(tag)", "fewer-unseen-\(tag)", "fewer-heard-\(tag)")
        await load([listed, unseen, heard], database: database)

        let d = AppStorageKeys.store
        let now = Date().timeIntervalSince1970 * 1000
        ListeningStore.store(unseen, entry: [321, now, 1000])
        ListeningStore.store(heard, entry: [1000, now, 1000])
        d.set(1.5, forKey: AppStorageKeys.playbackRate(unseen))
        d.set([1.0], forKey: PlayedTail.key(unseen))
        JumpRingRows.matching(d).setEntry(CarrierRowsSpec.entryOwner, unseen, [[1, 2, 3, 4, 5, 6]])
        BookmarkCacheRows.matching(d).setEntry(CarrierRowsSpec.entryOwner, unseen,
                                               [ABSBookmark(libraryItemId: unseen, title: "Mark", time: 60, createdAt: 1)])

        // The same server, the same one library: the person sees fewer books.
        for _ in 1...2 { await load(named == 0 ? [] : [listed], database: database) }

        #expect(ListeningStore.backup(unseen)?.first == 321, "the place is gone")
        #expect(ListeningStore.backup(heard)?.first == 1000, "the mark heard is gone")
        #expect(d.object(forKey: AppStorageKeys.playbackRate(unseen)) as? Double == 1.5, "the speed is gone")
        #expect(d.object(forKey: PlayedTail.key(unseen)) != nil, "the end heard is gone")
        #expect(JumpRingRows.matching(d).entry(CarrierRowsSpec.entryOwner, unseen) != nil, "the jumps are gone")
        #expect(BookmarkCacheRows.matching(d).entry(CarrierRowsSpec.entryOwner, unseen) != nil, "the bookmarks are gone")
        #expect(ItemOwnerShelf.app?.read().value?.owner(of: unseen) == "https://one.example",
                "nobody knows any more whose book it is")
    }

    @Test("a book that a quiet refresh brings is known by its server, as one of a full load")
    func aRefreshNamesTheOwner() async throws {
        let saved = ABSServerSwitchTests.Saved()
        defer { saved.restore() }
        AppStorageKeys.noteABSSignIn("https://one.example", nowMs: 1)
        let tag = UUID().uuidString
        let (first, added) = ("li_first-\(tag)", "li_added-\(tag)")
        let provider = MockProvider()
        provider.items = [CatalogDatabaseTests.item(first, title: "First")]
        let model = LibraryViewModel(provider: provider, database: OwnDatabase.make())
        await model.loadLibrary()
        try #require(ItemOwnerShelf.app?.read().value?.owner(of: first) == "https://one.example", "the precondition: a full load names its server")
        provider.items.append(CatalogDatabaseTests.item(added, title: "Added"))
        await model.refreshProgress()
        try #require(model.entries.contains { $0.id == added }, "the precondition: the refresh brought its list")
        #expect(ItemOwnerShelf.app?.read().value?.owner(of: added) == "https://one.example", "nobody knows whose book it is")
    }

    /// One course: heard on while the server has no such book any more, its
    /// answer to the place, a whole list without the book, the next start.
    /// Nothing sounds: the title is really loaded, its engine is not needed.
    @Test("a downloaded book the server no longer lists begins where it was heard last, after every load", .heldTrack)
    func aDownloadGoesOnWithoutItsServer() async throws {
        let saved = ABSServerSwitchTests.Saved()
        defer { saved.restore() }
        AppStorageKeys.noteABSSignIn("https://one.example", nowMs: 1)
        let database = OwnDatabase.make()
        let tag = UUID().uuidString
        let (book, other) = ("li_download-\(tag)", "li_other-\(tag)")
        await load([book, other], database: database)
        // The server took 20; then the book left it and was heard on to 41.
        ListeningStore.noteFlushed(book, position: 20, atMs: RestoreAsksFirstTests.ago(30), epoch: nil)
        ListeningStore.record(book, position: 41, duration: 60, atMs: RestoreAsksFirstTests.ago(5))
        let queue = SyncQueue(storage: SyncQueueSwitchTests.Storage(), defaults: AppStorageKeys.store)
        await queue.enqueue(itemId: book, currentTime: 41, duration: 60, isFinished: false)
        let server = Server(books: [other])
        await queue.flush { _ in ProgressTarget(key: "main", client: server) }
        try #require(!queue.hasPendingUpdate(itemId: book), "the precondition: the server's 404 took the place out of the queue")

        let kept = RestoreAsksFirstTests.Server(file: try HeldTrack.address(), id: book, position: 0, minutesAgo: 600)
        kept.offline = true
        for round in 1...2 {
            await load([other], database: database)
            let model = PlayerViewModel(provider: kept, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            defer { if !model.isStopped { model.stop() } }
            await model.load(item: kept.kept, isOfflineFallback: true, detailIsKept: true)
            model.player = nil
            #expect(model.currentTime == 41, "load \(round): the download begins at \(model.currentTime)")
        }
    }

    // MARK: - An answer that names no book

    /// A server with the given book libraries; each holds its own books.
    final class Libraries: AudioProvider {
        let libraries: [ABSLibrary]
        let books: [String: [Maer.LibraryItem]]
        init(_ books: [String: [String]]) {
            libraries = books.keys.sorted().map { ABSLibrary(id: $0, name: $0, mediaType: "book") }
            self.books = books.mapValues { ids in
                ids.map { id in
                    Maer.LibraryItem(id: id, media: LibraryItemMedia(
                        metadata: LibraryItemMetadata(title: id, authorName: nil, narratorName: nil,
                                                      seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                        duration: 100, chapters: nil, tracks: nil), addedAt: nil)
                }
            }
        }
        var providerId: String { "two-libraries" }
        var keepsMarksOnDevice: Bool { false }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { libraries }
        func fetchLibraryItems(libraryId: String) async throws -> [Maer.LibraryItem] { books[libraryId] ?? [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw NSError(domain: "two-libraries", code: 404) }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    @Test("through the load path: an answer of total 0 after five books keeps the grid, the rows on disk, the stand and the speed, and the two start rows; a list of four shows four")
    func anEmptyAnswerAfterBooksKeepsEverything() async throws {
        let saved = ABSServerSwitchTests.Saved()
        defer { saved.restore() }
        AppStorageKeys.set("https://one.example", for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set("mock-lib", for: AppStorageKeys.selectedLibraryId)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("maer-empty-answer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path)

        let ids = (0..<5).map { "empty-\($0)-\(UUID().uuidString)" }
        let started = ids[0]
        // A started book that only the server's start rows name, on no page.
        let seedOnly = "empty-seed-\(UUID().uuidString)"
        let d = AppStorageKeys.store
        func book(_ id: String, added: Double) -> Maer.LibraryItem {
            Maer.LibraryItem(id: id, media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: id, authorName: nil, narratorName: nil,
                                              seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                duration: 100, chapters: nil, tracks: nil), addedAt: added)
        }
        let five = ids.enumerated().map { book($0.element, added: Double(1000 + $0.offset)) }
        let provider = MockProvider()
        provider.items = five
        let now = Date().timeIntervalSince1970 * 1000
        provider.progress = [started: BookProgress(fraction: 0.4, isFinished: false, lastUpdate: now),
                             seedOnly: BookProgress(fraction: 0.3, isFinished: false, lastUpdate: now)]
        provider.seed = LibrarySeed(continueListening: [book(seedOnly, added: 999)], recentlyAdded: [])
        let model = LibraryViewModel(provider: provider, database: database)
        // The start read of the rows: an empty table, read whole.
        await model.showCachedLibraryIfAvailable()
        await model.loadLibrary()
        await model._testAwaitCacheWrite()
        ListeningStore.store(started, entry: [321, Date().timeIntervalSince1970 * 1000])
        d.set(1.5, forKey: AppStorageKeys.playbackRate(started))
        func shown() -> Set<String> { Set(model.entries.map(\.id)).intersection(ids) }
        func onDisk() async throws -> Set<String> {
            let rows = try await LibraryRowStore(connection: try database.connection())
            return Set(try await rows.loadAllCounted().cache?.items.map(\.id) ?? []).intersection(ids)
        }
        let keptBefore = try await onDisk()
        #expect(shown().count == 5 && keptBefore.count == 5, "the precondition: five books shown and kept")
        #expect(model.continueListening.contains { $0.id == started }, "the precondition: the started book continues")
        #expect(model.continueListening.contains { $0.id == seedOnly }, "the precondition: the book of the start rows continues")

        // The server answers total 0.
        provider.items = []
        provider.seed = LibrarySeed()
        await model.loadLibrary()
        await model._testAwaitCacheWrite()
        #expect(shown().count == 5, "the grid emptied on an empty answer")
        let keptAfter = try await onDisk()
        #expect(keptAfter.count == 5, "the empty answer was kept as the offline copy")
        #expect(ListeningStore.backup(started)?.first == 321, "the empty answer removed the stand")
        #expect(d.object(forKey: AppStorageKeys.playbackRate(started)) as? Double == 1.5, "the empty answer removed the speed")
        #expect(model.continueListening.contains { $0.id == started }, "Continue emptied with the empty seed")
        #expect(Set(model.recentlyAdded.map(\.id)).intersection(ids).count == 5, "Recently Added emptied with the empty seed")
        // A later rebuild reads the start rows the load kept.
        await model.refreshContinueRows()
        #expect(model.continueListening.contains { $0.id == seedOnly }, "a later rebuild read the empty start rows of the held answer")

        // The other way: a list of four after five is whole and shows four.
        provider.items = Array(five.dropFirst())
        await model.loadLibrary()
        await model._testAwaitCacheWrite()
        #expect(shown() == Set(ids.dropFirst()), "a list of four was not shown")
        #expect(ListeningStore.backup(started)?.first == 321, "a list without the book removed its stand")
    }

    @Test("a switch to a library that is really empty shows it empty, as the answer of another library is not held, and the stands of the other one stay")
    func aSwitchToAnEmptyLibraryShowsItEmpty() async throws {
        AppStorageKeys.set("https://one.example", for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set("lib-a", for: AppStorageKeys.selectedLibraryId)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("maer-switch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path)
        let ids = (0..<5).map { "switch-\($0)-\(UUID().uuidString)" }
        let started = ids[0]
        let model = LibraryViewModel(provider: Libraries(["lib-a": ids, "lib-b": []]), database: database)
        await model.showCachedLibraryIfAvailable()
        await model.loadLibrary()
        await model._testAwaitCacheWrite()
        ListeningStore.store(started, entry: [321, Date().timeIntervalSince1970 * 1000])
        #expect(Set(model.entries.map(\.id)).intersection(ids).count == 5, "the precondition: the books of A are shown")

        // The person picks the other library, which holds no book.
        AppStorageKeys.set("lib-b", for: AppStorageKeys.selectedLibraryId)
        await model.loadLibrary()
        #expect(Set(model.entries.map(\.id)).intersection(ids).isEmpty, "the empty library showed the books of the other one")
        #expect(model._testLibraryId == "lib-b", "the page kept the other library")
        #expect(ListeningStore.backup(started)?.first == 321, "the switch removed the stand of the other library")
    }
}
#endif
