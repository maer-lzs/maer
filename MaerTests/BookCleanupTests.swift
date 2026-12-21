// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The cleanup after a fully loaded audiobook library removes the keys of
/// audiobooks that are gone, and nothing of any other source.
@Suite(.serialized)
struct BookCleanupTests {
    @Test("the cleanup removes only raw audiobook identifiers, position and speed alike")
    @MainActor
    func onlyRawBookIdsGo() {
        let name = "book-cleanup-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let rings = JumpRingRows.matching(defaults)
        let bookmarks = BookmarkCacheRows.matching(defaults)
        let owner = CarrierRowsSpec.entryOwner
        // One title per source, and a namespace that does not exist yet.
        let kept = "li_book_kept", gone = "li_book_gone"
        let others = ["rss:feed:ep", "abspod:ep", "local:file", "sub:song", "jf:song",
                      "jam:album", "lva:book", "zz:new"]
        for id in [kept, gone] + others {
            ListeningStore.store(id, entry: [120, 1_000, 600], in: defaults)
            defaults.set(Float(1.5), forKey: AppStorageKeys.playbackRate(id))
            rings.setEntry(owner, id, [[1.0, 2, 3, 4, 5, 6]])
            bookmarks.setEntry(owner, id, [ABSBookmark(libraryItemId: id, title: "Mark", time: 60, createdAt: 1)])
        }
        AppStorageKeys.cleanupPerBookKeys(validItemIds: [kept], in: defaults)
        CarrierRowStores.cleanupPerBookRows(validItemIds: [kept], in: defaults)

        #expect(ListeningStore.backup(gone, in: defaults) == nil, "a book the library no longer holds goes")
        #expect(defaults.object(forKey: AppStorageKeys.playbackRate(gone)) == nil, "and its speed with it")
        #expect(rings.entry(owner, gone) == nil, "and its jump ring with it")
        #expect(bookmarks.entry(owner, gone) == nil, "and the offline copy of its bookmarks with it")
        for id in [kept] + others {
            #expect(ListeningStore.backup(id, in: defaults) == [120, 1_000, 600], "\(id) keeps its position")
            #expect(defaults.float(forKey: AppStorageKeys.playbackRate(id)) == 1.5, "\(id) keeps its speed")
            #expect(rings.entry(owner, id) != nil, "\(id) keeps its jump ring")
            #expect(bookmarks.entry(owner, id) != nil, "\(id) keeps its bookmarks")
        }
    }

    @Test("the rule is positive, an identifier without a namespace and not in the library")
    func theRuleIsPositive() {
        let valid: Set<String> = ["li_kept"]
        #expect(AppStorageKeys.prunedByBookCleanup("li_gone", validItemIds: valid))
        #expect(!AppStorageKeys.prunedByBookCleanup("li_kept", validItemIds: valid))
        for id in ["sub:x", "jf:x", "jam:x", "lva:x", "gut:x", "radio:x", "rss:f:x", "abspod:x", "local:x", "zz:x"] {
            #expect(!AppStorageKeys.prunedByBookCleanup(id, validItemIds: valid), "\(id) is not the cleanup's to judge")
        }
    }

    @Test("a second book library: the list of one library does not judge the books of the other")
    func oneLibraryDoesNotJudgeTheOther() {
        #expect(AppStorageKeys.listJudgesEveryBook(bookLibraries: 1))
        #expect(!AppStorageKeys.listJudgesEveryBook(bookLibraries: 2), "the other library's books are absent, not gone")
        #expect(!AppStorageKeys.listJudgesEveryBook(bookLibraries: nil), "an unknown number knows nothing")
        #expect(!AppStorageKeys.listJudgesEveryBook(bookLibraries: 0))
    }

    @Test("the book keys go only into cleanUpPerBook and only behind the rule", .needsTheSources)
    func theLoadCleansOnlyBehindTheRule() throws {
        let code = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/ViewModels/LibraryViewModel.swift"), encoding: .utf8))
        let body = try #require(code.components(separatedBy: "private func cleanUpPerBook(").dropFirst().first)
        let guardAt = try #require(body.range(of: "AppStorageKeys.listJudgesEveryBook(bookLibraries:"))
        let rowsAt = try #require(body.range(of: "CarrierRowStores.cleanupPerBookRows("))
        #expect(guardAt.lowerBound < rowsAt.lowerBound, "the rows go before the rule asks")
        for call in ["cleanupPerBookRows(", "cleanupPerBookKeys("] {
            #expect(code.components(separatedBy: call).count - 1 == 1, "\(call) stands outside the one cleanup")
        }
        // Both load paths end in finishLoad, which calls the one cleanup.
        #expect(code.components(separatedBy: "finishLoad(full:").count - 1 == 3,
                "both load paths end in finishLoad")
        #expect(code.components(separatedBy: "cleanUpPerBook(full:").count - 1 == 1,
                "both load paths hand their full list to the one cleanup")
    }

    /// A server with the given book libraries; each holds its own books.
    @MainActor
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

    @Test("through the load path: the second book library leaves state and speed of the first in place, a single one cleans up")
    @MainActor
    func theLoadOfASecondLibraryKeepsTheFirst() async throws {
        let keys = [AppStorageKeys.selectedLibraryId, AppStorageKeys.absSignedInServer, AppStorageKeys.absLastFullLoadServer,
                    AppStorageKeys.absMoreThanOneServer]
        let saved = keys.map { ($0, AppStorageKeys.object($0)) }
        defer { for (key, value) in saved { AppStorageKeys.set(value, for: key) } }
        let ownersFile = ItemOwnerShelf.app?.file
        let savedOwners = ownersFile.flatMap { try? Data(contentsOf: $0) }
        defer {
            if let ownersFile {
                if let savedOwners { try? savedOwners.write(to: ownersFile, options: .atomic) } else { try? FileManager.default.removeItem(at: ownersFile) }
            }
        }
        // One server, loaded fully before: the cleanup asks only the libraries.
        AppStorageKeys.set("https://one.example", for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set("https://one.example", for: AppStorageKeys.absLastFullLoadServer)
        AppStorageKeys.set(nil, for: AppStorageKeys.absMoreThanOneServer)
        let d = UserDefaults.standard
        let bookA = "lib2-a-\(UUID().uuidString)"
        let bookB = "lib2-b-\(UUID().uuidString)"
        defer {
            ListeningStore.forgetBackups(where: { $0 == bookA })
            d.removeObject(forKey: AppStorageKeys.playbackRate(bookA))
        }
        func plant() {
            ListeningStore.store(bookA, entry: [321, Date().timeIntervalSince1970 * 1000])
            d.set(1.5, forKey: AppStorageKeys.playbackRate(bookA))
        }
        /// One database for the whole case: each load reads what the load
        /// before kept, never what the app keeps.
        let database = OwnDatabase.make()
        @discardableResult
        func load(_ provider: Libraries, database: MaerDatabase) async -> Bool {
            AppStorageKeys.set("lib-b", for: AppStorageKeys.selectedLibraryId)
            let model = LibraryViewModel(provider: provider, database: database)
            await model.loadLibrary()
            // The key sweep runs detached after the load: its end, not a clock.
            // may be nil: the caller returns whether a sweep ran.
            await model.keySweep?.value
            return model.keySweep != nil
        }

        plant()
        #expect(await !load(Libraries(["lib-a": [bookA], "lib-b": [bookB]]), database: database),
                "the second library set off a sweep of keys")
        #expect(ListeningStore.backup(bookA)?.first == 321, "the second library cleaned the first one's stand")
        #expect(d.object(forKey: AppStorageKeys.playbackRate(bookA)) as? Double == 1.5, "the second library cleaned the speed")
        #expect(ItemOwnerShelf.app?.read().value?.owner(of: bookB) == "https://one.example",
                "a full list that judges not every book did not name its books in the register")

        // The same server with one library: the book that left goes.
        #expect(await load(Libraries(["lib-b": [bookB]]), database: database), "one library set off no sweep of keys")
        #expect(ListeningStore.backup(bookA) == nil, "one library no longer cleans a book that left")
        #expect(d.object(forKey: AppStorageKeys.playbackRate(bookA)) == nil)
    }

    @Test("through the load path: an answer of total 0 after five books keeps the grid, the rows on disk, the stand and the speed, and the two start rows; a list of four still cleans the one that left")
    @MainActor
    func anEmptyAnswerAfterBooksKeepsEverything() async throws {
        let keys = [AppStorageKeys.selectedLibraryId, AppStorageKeys.absSignedInServer, AppStorageKeys.absLastFullLoadServer,
                    AppStorageKeys.absMoreThanOneServer]
        let saved = keys.map { ($0, AppStorageKeys.object($0)) }
        defer { for (key, value) in saved { AppStorageKeys.set(value, for: key) } }
        let ownersFile = ItemOwnerShelf.app?.file
        let savedOwners = ownersFile.flatMap { try? Data(contentsOf: $0) }
        defer {
            if let ownersFile {
                if let savedOwners { try? savedOwners.write(to: ownersFile, options: .atomic) } else { try? FileManager.default.removeItem(at: ownersFile) }
            }
        }
        // One server with one library, loaded fully before: the cleanup would run.
        AppStorageKeys.set("https://one.example", for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set("https://one.example", for: AppStorageKeys.absLastFullLoadServer)
        AppStorageKeys.set(nil, for: AppStorageKeys.absMoreThanOneServer)
        AppStorageKeys.set("mock-lib", for: AppStorageKeys.selectedLibraryId)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("maer-empty-answer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path)

        let ids = (0..<5).map { "empty-\($0)-\(UUID().uuidString)" }
        let started = ids[0]
        // A started book that only the server's start rows name, on no page.
        let seedOnly = "empty-seed-\(UUID().uuidString)"
        let d = UserDefaults.standard
        defer {
            for id in ids {
                ListeningStore.forgetBackups(where: { $0 == id })
                d.removeObject(forKey: AppStorageKeys.playbackRate(id))
            }
        }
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
        // may be nil: a load without a sweep leaves the stand the case reads after it.
        await model.keySweep?.value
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
        let swept = model.keySweep != nil
        // may be nil: swept above keeps whether it ran.
        await model.keySweep?.value
        await model._testAwaitCacheWrite()
        #expect(shown().count == 5, "the grid emptied on an empty answer")
        let keptAfter = try await onDisk()
        #expect(keptAfter.count == 5, "the empty answer was kept as the offline copy")
        #expect(!swept, "the empty answer set off the cleanup")
        #expect(ListeningStore.backup(started)?.first == 321, "the empty answer removed the stand")
        #expect(d.object(forKey: AppStorageKeys.playbackRate(started)) as? Double == 1.5, "the empty answer removed the speed")
        #expect(model.continueListening.contains { $0.id == started }, "Continue emptied with the empty seed")
        #expect(Set(model.recentlyAdded.map(\.id)).intersection(ids).count == 5, "Recently Added emptied with the empty seed")
        // A later rebuild reads the start rows the load kept.
        await model.refreshContinueRows()
        #expect(model.continueListening.contains { $0.id == seedOnly }, "a later rebuild read the empty start rows of the held answer")

        // The other way: a list of four after five is whole and cleans the one that left.
        provider.items = Array(five.dropFirst())
        await model.loadLibrary()
        // may be nil: the expectations after it read what the sweep left.
        await model.keySweep?.value
        await model._testAwaitCacheWrite()
        #expect(shown() == Set(ids.dropFirst()), "a list of four was not shown")
        #expect(ListeningStore.backup(started) == nil, "a list without the book kept its stand")
    }

    @Test("a switch to a library that is really empty shows it empty, as the answer of another library is not held; with two libraries nothing is cleaned, as before")
    @MainActor
    func aSwitchToAnEmptyLibraryShowsItEmpty() async throws {
        let keys = [AppStorageKeys.selectedLibraryId, AppStorageKeys.absSignedInServer, AppStorageKeys.absLastFullLoadServer,
                    AppStorageKeys.absMoreThanOneServer]
        let saved = keys.map { ($0, AppStorageKeys.object($0)) }
        defer { for (key, value) in saved { AppStorageKeys.set(value, for: key) } }
        AppStorageKeys.set("https://one.example", for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set("https://one.example", for: AppStorageKeys.absLastFullLoadServer)
        AppStorageKeys.set(nil, for: AppStorageKeys.absMoreThanOneServer)
        AppStorageKeys.set("lib-a", for: AppStorageKeys.selectedLibraryId)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("maer-switch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path)
        let ids = (0..<5).map { "switch-\($0)-\(UUID().uuidString)" }
        let started = ids[0]
        defer { ListeningStore.forgetBackups(where: { ids.contains($0) }) }
        let model = LibraryViewModel(provider: Libraries(["lib-a": ids, "lib-b": []]), database: database)
        await model.showCachedLibraryIfAvailable()
        await model.loadLibrary()
        // may be nil: a load without a sweep leaves the stand the case reads after it.
        await model.keySweep?.value
        await model._testAwaitCacheWrite()
        ListeningStore.store(started, entry: [321, Date().timeIntervalSince1970 * 1000])
        #expect(Set(model.entries.map(\.id)).intersection(ids).count == 5, "the precondition: the books of A are shown")

        // The person picks the other library, which holds no book.
        AppStorageKeys.set("lib-b", for: AppStorageKeys.selectedLibraryId)
        await model.loadLibrary()
        let swept = model.keySweep != nil
        // may be nil: swept above keeps whether it ran; the case wants none.
        await model.keySweep?.value
        #expect(Set(model.entries.map(\.id)).intersection(ids).isEmpty, "the empty library showed the books of the other one")
        #expect(model._testLibraryId == "lib-b", "the page kept the other library")
        #expect(!swept, "a switch with two libraries set off a sweep")
        #expect(ListeningStore.backup(started)?.first == 321, "the switch cleaned the stand of the other library")
    }
}
#endif
