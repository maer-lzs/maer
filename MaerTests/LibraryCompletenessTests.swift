// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The library is whole by its distinct ids, never by the number of
/// entries, and a server without a total is paged until a short page.
@Suite(.ownStores)
struct LibraryCompletenessTests {
    @Test("the list is full with as many distinct ids as total; without total it ends at a short page")
    func wholeByDistinctIds() {
        typealias Rule = LibraryCompleteness
        func step(_ before: Int, _ after: Int, page: Int, total: Int) -> Rule.Step {
            Rule.afterPage(distinctBefore: before, distinctAfter: after, pageCount: page, pageSize: 50, total: total)
        }
        #expect(step(150, 200, page: 50, total: 200) == .reachedTotal)
        #expect(step(150, 199, page: 50, total: 200) == .askMore, "a book sent twice made the list whole")
        // With a total, a short page in the middle does not end the list.
        #expect(step(0, 40, page: 40, total: 200) == .askMore, "a short page ended a list with a total")
        // A page that brings nothing new stops, with or without a total.
        #expect(step(59, 59, page: 60, total: 60) == .stalled)
        #expect(step(40, 40, page: 0, total: 200) == .stalled)
        #expect(step(50, 50, page: 50, total: Rule.unknownTotal) == .stalled)
        // No total: the first page is not all of it, a short page ends it.
        #expect(step(0, 50, page: 50, total: Rule.unknownTotal) == .askMore)
        #expect(step(50, 73, page: 23, total: Rule.unknownTotal) == .endedShort)
        // An empty first page without a total is no empty library; an empty
        // page after a whole number of full pages ends the list.
        #expect(step(0, 0, page: 0, total: Rule.unknownTotal) == .stalled,
                "an empty first page counted as a whole library, and the cleanup took the books' rows")
        #expect(step(50, 50, page: 0, total: Rule.unknownTotal) == .endedShort)
        #expect(step(50, 50, page: 10, total: Rule.unknownTotal) == .stalled, "a short page of books held already ended the list")
        #expect(Rule.isWhole(.reachedTotal) && Rule.isWhole(.endedShort))
        #expect(!Rule.isWhole(.stalled) && !Rule.isWhole(.askMore), "a stopped or cut list counted as whole")
    }

    /// A source on the default paging (every page is the whole list) whose
    /// list holds one book twice, longer than a page.
    @MainActor
    final class SamePageTwice: AudioProvider {
        let books: [Maer.LibraryItem]
        var asks = 0
        init() {
            let ids = (0..<59).map { "same-page-\($0)" } + ["same-page-0"]
            books = BookCleanupTests.Libraries(["lib-same": ids]).books["lib-same"] ?? []
        }
        var providerId: String { "same-page-twice" }
        var keepsMarksOnDevice: Bool { false }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [ABSLibrary(id: "lib-same", name: "lib-same", mediaType: "book")] }
        func fetchLibraryItems(libraryId: String) async throws -> [Maer.LibraryItem] {
            asks += 1
            return books
        }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw NSError(domain: "same-page-twice", code: 404) }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    @Test("the loop against the paging default with a duplicate id: it ends after the second page, and the list is not full",
          .timeLimit(.minutes(1)))
    @MainActor
    func theDefaultPagingEnds() async throws {
        AppStorageKeys.set("lib-same", for: AppStorageKeys.selectedLibraryId)
        let since = Date()
        let provider = SamePageTwice()
        let model = LibraryViewModel(provider: provider, database: OwnDatabase.make())
        await model.loadLibrary()
        // may be nil: the case wants no sweep and reads it right after.
        await model.keySweep?.value
        #expect(provider.asks == 2, "the load asked the same page \(provider.asks) times")
        #expect(model.keySweep == nil, "a list that never reached its total handed its ids to the cleanup")
        let stops = try AppLogLines.library(since: since, prefix: "LIBRARY page 1 brought no new book, loading stops ids=59")
        #expect(!stops.isEmpty, "the stop is silent")
    }

    private static func book(_ id: String) -> Maer.LibraryItem {
        Maer.LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil), addedAt: nil)
    }

    /// The ids of the offline copy, read past the model.
    private static func kept(_ database: MaerDatabase) async throws -> [String] {
        let rows = try await LibraryRowStore(connection: try database.connection())
        return (try await rows.loadAllCounted().cache?.items ?? []).map(\.id).sorted()
    }

    /// That neither cleans up per book stands in
    /// `ABSServerSwitchTests.aListThatIsNotWholeCleansNothing`, in line with
    /// the other cases that write the register of owners.
    @Test("a page that fails ends the load with a line: what came is shown and not kept; whole, every page is asked and the list kept",
          .timeLimit(.minutes(1)))
    @MainActor
    func theLibraryAsksTheRule() async throws {
        AppStorageKeys.set("whole-lib", for: AppStorageKeys.selectedLibraryId)
        let database = OwnDatabase.make()
        let provider = MockProvider()
        provider.itemsByLibrary = ["whole-lib": (0..<120).map { Self.book("whole-\($0)") }]
        let model = LibraryViewModel(provider: provider, database: database)
        func shown() -> Int { model.entries.filter { $0.id.hasPrefix("whole-") }.count }
        func pages() -> [String] { provider.asked.filter { $0.hasPrefix("page") } }

        provider.failsFromPage = 1
        let since = Date()
        await model.loadLibrary()
        await model._testAwaitCacheWrite()
        #expect(pages() == ["page 0 whole-lib", "page 1 whole-lib"])
        #expect(shown() == 50, "the page that came is not shown: \(shown())")
        #expect(try await Self.kept(database).isEmpty, "a partial list became the offline copy")
        let aborts = try AppLogLines.library(since: since, prefix: "LIBRARY page 1 failed, the list stays partial:")
        #expect(!aborts.isEmpty, "the abort is silent")

        provider.failsFromPage = .max
        await model.loadLibrary()
        await model._testAwaitCacheWrite()
        #expect(pages().suffix(3) == ["page 0 whole-lib", "page 1 whole-lib", "page 2 whole-lib"])
        #expect(shown() == 120, "the whole list is not shown: \(shown())")
        #expect(try await Self.kept(database).count == 120, "a whole list was not kept")
    }

    @Test("a server that names no total is not taken for one whose first page is all of it")
    func aServerWithoutATotalIsAskedOn() async throws {
        let server = try await LoopbackServer.start { request in
            .answer(.json(request.path.contains("counted") ? #"{"results":[],"total":7}"# : #"{"results":[]}"#))
        }
        defer { server.stop() }
        let client = APIClient(baseURL: server.url(), token: "t")
        #expect(try await client.fetchLibraryItemsPage(libraryId: "counted", limit: 50, page: 0).total == 7)
        #expect(try await client.fetchLibraryItemsPage(libraryId: "bare", limit: 50, page: 0).total == LibraryCompleteness.unknownTotal)
    }

    @Test("a page that fails takes no shown book away and lets the new ones of the first page in; another library's books are no stock",
          .timeLimit(.minutes(1)))
    @MainActor
    func aFailedPageShrinksNothing() async throws {
        let ids = (0..<120).map { "paging-\($0)" }
        let others = (0..<70).map { "paging-other-\($0)" }
        // It names a second book library, so a whole list sets off no cleanup of keys.
        let provider = MockProvider()
        provider.itemsByLibrary = ["paging-a": ids.map { Self.book($0) }, "paging-b": others.map { Self.book($0) }]
        let model = LibraryViewModel(provider: provider, database: OwnDatabase.make())
        func shown() -> Set<String> { Set(model.entries.map(\.id)).filter { $0.hasPrefix("paging-") } }

        AppStorageKeys.set("paging-a", for: AppStorageKeys.selectedLibraryId)
        await model.loadLibrary()
        #expect(shown() == Set(ids), "the precondition: the whole library is shown")

        provider.failsFromPage = 1
        provider.itemsByLibrary["paging-a"] = (["paging-new"] + ids).map { Self.book($0) }
        AppStorageKeys.set("paging-a", for: AppStorageKeys.selectedLibraryId)
        await model.loadLibrary()
        #expect(shown() == Set(ids + ["paging-new"]), "a failed page left \(shown().count) of 121 books")
        #expect(model.keySweep == nil, "a partial list set off the cleanup")

        AppStorageKeys.set("paging-b", for: AppStorageKeys.selectedLibraryId)
        await model.loadLibrary()
        #expect(shown() == Set(others.prefix(50)), "the library left stands among the books of the new one")
    }

    @Test("what is shown: a whole list as it came, a partial one over the stock, its books renewed in their places")
    func whatIsShown() {
        struct Book: Identifiable, Equatable { let id: Int; var title = "old" }
        let held = [Book(id: 1), Book(id: 2), Book(id: 3)]
        let loaded = [Book(id: 2, title: "new"), Book(id: 4, title: "new")]
        #expect(LibraryCompleteness.shown(.reachedTotal, loaded: loaded, held: held) == loaded)
        #expect(LibraryCompleteness.shown(.endedShort, loaded: loaded, held: held) == loaded)
        for step in [LibraryCompleteness.Step.askMore, .stalled] {
            #expect(LibraryCompleteness.shown(step, loaded: loaded, held: held)
                    == [Book(id: 1), Book(id: 2, title: "new"), Book(id: 3), Book(id: 4, title: "new")])
            #expect(LibraryCompleteness.shown(step, loaded: loaded, held: []) == loaded)
        }
    }

    @Test("a whole but empty list after books holds: no copy, no cleanup; a real list or an empty device do not")
    func anEmptyWholeListHoldsAfterBooks() {
        #expect(LibraryCompleteness.emptyAnswerHolds(listed: 0, heldBefore: 5),
                "an empty answer after five books removed what the device held of them")
        #expect(!LibraryCompleteness.emptyAnswerHolds(listed: 0, heldBefore: 0), "an empty library never empties")
        #expect(!LibraryCompleteness.emptyAnswerHolds(listed: 3, heldBefore: 5), "a list with books holds back its cleanup")
    }

    @Test("an empty answer over a stock that could not be read holds: unread is not empty")
    func anUnreadableStockHolds() {
        #expect(LibraryCompleteness.emptyAnswerHolds(listed: 0, heldBefore: nil),
                "an unread stock counted as empty, and the empty answer cleaned up")
    }

    @Test("an empty answer over books the device holds keeps them shown and stored", .timeLimit(.minutes(1)))
    @MainActor
    func theLoadAsksTheRuleBeforeKeeping() async throws {
        AppStorageKeys.set("whole-lib", for: AppStorageKeys.selectedLibraryId)
        let database = OwnDatabase.make()
        let provider = MockProvider()
        provider.itemsByLibrary = ["whole-lib": ["held-1", "held-2"].map(Self.book)]
        let model = LibraryViewModel(provider: provider, database: database)
        // The start reads the rows, so the stock is known.
        await model.showCachedLibraryIfAvailable()
        await model.loadLibrary()
        await model._testAwaitCacheWrite()

        provider.itemsByLibrary = ["whole-lib": []]
        await model.loadLibrary()
        await model._testAwaitCacheWrite()
        #expect(model.entries.map(\.id).filter { $0.hasPrefix("held-") }.sorted() == ["held-1", "held-2"], "an empty answer emptied the shelf")
        let stored = try await Self.kept(database)
        #expect(stored == ["held-1", "held-2"], "an empty answer replaced the offline copy: \(stored)")
    }
}
#endif
