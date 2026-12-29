// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What the library takes from its rows when the server does not answer: the
/// progress it does not know, and only the books of the chosen library.
@MainActor
@Suite(.ownStores)
struct LibraryFallbackTests {
    private struct ListNotRead: Error {}

    private static func item(_ id: String) -> Maer.LibraryItem {
        Maer.LibraryItem(id: id, media: LibraryItemMedia(
            metadata: LibraryItemMetadata(title: id, authorName: nil, narratorName: nil, seriesName: nil,
                                          genres: nil, publishedYear: nil, description: nil),
            duration: 100, chapters: nil, tracks: nil), addedAt: 1)
    }

    private static let heard = BookProgress(fraction: 0.4, isFinished: false, lastUpdate: 1, currentTime: 40)

    /// The rows as an earlier run left them.
    private static func keep(_ ids: [String], of library: String?, progress: [String: BookProgress] = [:],
                             in database: MaerDatabase) async throws {
        let rows = try await LibraryRowStore(connection: try database.connection())
        try await rows.replaceAll(LibraryDiskCache(items: ids.map(item), progress: progress, libraryId: library))
    }

    private static func kept(in database: MaerDatabase) async throws -> LibraryDiskCache? {
        try await LibraryRowStore(connection: try database.connection()).loadAllCounted().cache
    }

    private func shown(_ model: LibraryViewModel) -> Set<String> {
        Set(model.entries.map(\.id)).intersection(["b1", "b2"])
    }

    // MARK: - The progress

    /// The car loads at a cold start, so the rows were never shown.
    @Test("a load whose progress did not come takes the stored one, shows it and keeps it")
    func aFailedProgressTakesTheStoredOne() async throws {
        let database = OwnDatabase.make()
        try await Self.keep(["b1"], of: nil, progress: ["b1": Self.heard], in: database)
        let provider = MockProvider()
        provider.items = ["b1", "b2"].map(Self.item)
        provider.failProgress = true
        let model = LibraryViewModel(provider: provider, database: database)
        await model.loadLibrary()
        await model._testAwaitCacheWrite()
        #expect(model.entry(id: "b1")?.progress?.fraction == 0.4, "a heard book reads as never heard")
        let stored = try await Self.kept(in: database)
        #expect(stored?.items.map(\.id) == ["b1", "b2"], "the precondition: the list was kept")
        #expect(stored?.progress["b1"]?.fraction == 0.4, "nothing was written over the stored progress")
    }

    /// The rows do not read during the load, and read again afterwards.
    @Test("where the stored progress does not read either, nothing is written over it")
    func anUnknownProgressIsNotWritten() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let database = own.database()
        let connection = try database.connection()
        try await connection.execute("CREATE TABLE library_item (other TEXT)")
        let provider = MockProvider()
        provider.items = [Self.item("b1")]
        provider.failProgress = true
        let model = LibraryViewModel(provider: provider, database: database)
        await model.loadLibrary()
        #expect(shown(model) == ["b1"], "the precondition: the list came")

        try await connection.execute("DROP TABLE library_item")
        try await Self.keep(["b1"], of: nil, progress: ["b1": Self.heard], in: database)
        await model._testAwaitCacheWrite()
        #expect(try await Self.kept(in: database)?.progress["b1"]?.fraction == 0.4, "an unknown progress went over the stored one")

        provider.failProgress = false
        provider.progress = ["b1": BookProgress(fraction: 0.6, isFinished: false, lastUpdate: 2, currentTime: 60)]
        await model.loadLibrary()
        await model._testAwaitCacheWrite()
        #expect(try await Self.kept(in: database)?.progress["b1"]?.fraction == 0.6, "the next answer is not kept")
    }

    // MARK: - The books

    @Test("a failed load shows no kept books of another library, and says why the page is empty", arguments: [true, false])
    func theBooksOfAnotherLibraryStayAway(offline: Bool) async throws {
        AppStorageKeys.set("chosen", for: AppStorageKeys.selectedLibraryId)
        let database = OwnDatabase.make()
        try await Self.keep(["b1"], of: "other", in: database)
        let provider = MockProvider()
        provider.listFailure = offline ? URLError(.notConnectedToInternet) : ListNotRead()
        let model = LibraryViewModel(provider: provider, database: database)
        await model.showCachedLibraryIfAvailable()
        #expect(shown(model).isEmpty, "the start shows the books of another library")
        await model.loadLibrary()
        #expect(shown(model).isEmpty, "the books of another library stand for the chosen one")
        #expect(model.errorMessage != nil && !model.isShowingOfflineCache)
        #expect(try await Self.kept(in: database)?.items.map(\.id) == ["b1"], "the kept books are gone")
    }

    @Test("a failed load shows the kept books of the chosen library, and those that do not say whose they are", arguments: ["chosen", nil] as [String?])
    func theOwnBooksStand(library: String?) async throws {
        AppStorageKeys.set("chosen", for: AppStorageKeys.selectedLibraryId)
        let database = OwnDatabase.make()
        try await Self.keep(["b1"], of: library, in: database)
        let provider = MockProvider()
        provider.listFailure = ListNotRead()
        let model = LibraryViewModel(provider: provider, database: database)
        await model.loadLibrary()
        #expect(shown(model) == ["b1"] && model.errorMessage != nil, "the page says nothing beside the kept books")
    }

    @Test("after another library was chosen, a failed load takes the books of the one before off the page")
    func aChoiceWithoutAnAnswerShowsNoOldBooks() async throws {
        AppStorageKeys.set("one", for: AppStorageKeys.selectedLibraryId)
        let provider = MockProvider()
        provider.itemsByLibrary = ["one": [Self.item("b1")], "two": [Self.item("b2")]]
        let model = LibraryViewModel(provider: provider, database: OwnDatabase.make())
        await model.loadLibrary()
        await model._testAwaitCacheWrite()
        #expect(shown(model) == ["b1"], "the precondition: the first library stands")
        AppStorageKeys.set("two", for: AppStorageKeys.selectedLibraryId)
        provider.listFailure = ListNotRead()
        await model.loadLibrary()
        #expect(shown(model).isEmpty, "the books of the library before stand under the new choice")
        provider.listFailure = nil
        await model.loadLibrary()
        #expect(shown(model) == ["b2"] && model.errorMessage == nil)
    }

    @Test("after a load that failed, the return to the app loads the list, and the page says nothing any more: at a start over the kept books, and after another library was chosen without a network",
          arguments: [true, false])
    func aReturnLoadsWhatFailed(atStart: Bool) async throws {
        AppStorageKeys.set("one", for: AppStorageKeys.selectedLibraryId)
        let database = OwnDatabase.make()
        try await Self.keep(["b1"], of: "one", in: database)
        let provider = MockProvider()
        provider.itemsByLibrary = ["one": ["b1", "b2"].map(Self.item), "two": [Self.item("b2")]]
        let model = LibraryViewModel(provider: provider, database: database)
        if !atStart {
            await model.loadLibrary()
            await model._testAwaitCacheWrite()
            AppStorageKeys.set("two", for: AppStorageKeys.selectedLibraryId)
        }
        provider.listFailure = atStart ? ListNotRead() : URLError(.notConnectedToInternet)
        await model.loadLibrary()
        try #require(shown(model) == (atStart ? ["b1"] : []) && model.errorMessage != nil, "the precondition: the load failed")
        provider.listFailure = nil
        await model.refreshProgress()
        #expect(shown(model) == (atStart ? ["b1", "b2"] : ["b2"]), "the page stays on what the failed load left")
        #expect(model.errorMessage == nil, "the page still says \(model.errorMessage ?? "-")")
    }

    /// Sixty books of the library chosen second, of which the first page
    /// stands on the screen: a list that broke off is shown and not kept, so
    /// the rows still hold the library before.
    private static let second = (0..<60).map { "second-\($0)" }

    private static func afterABrokenLoadOfTheSecond(in database: MaerDatabase) async throws -> (model: LibraryViewModel, provider: MockProvider) {
        AppStorageKeys.set("one", for: AppStorageKeys.selectedLibraryId)
        let provider = MockProvider()
        provider.itemsByLibrary = ["one": [item("b1")], "two": second.map(item)]
        let model = LibraryViewModel(provider: provider, database: database)
        await model.loadLibrary()
        await model._testAwaitCacheWrite()
        AppStorageKeys.set("two", for: AppStorageKeys.selectedLibraryId)
        provider.failsFromPage = 1
        await model.loadLibrary()
        await model._testAwaitCacheWrite()
        let rows = try await Self.kept(in: database)
        try #require(rows?.items.map(\.id) == ["b1"], "the precondition: the rows hold the library before")
        try #require(books(model) == Set(second.prefix(50)), "the precondition: a part of the chosen library stands")
        return (model, provider)
    }

    private static func books(_ model: LibraryViewModel) -> Set<String> {
        Set(model.entries.map(\.id)).intersection(second + ["b1"])
    }

    nonisolated enum End: String, CaseIterable, Sendable {
        case refused, offline, cancelled
    }

    private static func failure(_ end: End) -> any Error {
        switch end {
        case .refused: ListNotRead()
        case .offline: URLError(.notConnectedToInternet)
        case .cancelled: CancellationError()
        }
    }

    @Test("the books of the chosen library on the screen stay when later loads fail or are cancelled, also while the rows hold another library",
          arguments: End.allCases)
    func theChosenBooksOnTheScreenStay(end: End) async throws {
        let database = OwnDatabase.make()
        let (model, provider) = try await Self.afterABrokenLoadOfTheSecond(in: database)
        provider.listFailure = Self.failure(end)
        for load in 1...2 {
            await model.loadLibrary()
            #expect(Self.books(model) == Set(Self.second.prefix(50)), "failed load \(load) took the books of the chosen library off the page")
            #expect((model.errorMessage == nil) == (end == .cancelled), "after failed load \(load) the page says \(model.errorMessage ?? "nothing")")
        }
        #expect(try await Self.kept(in: database)?.items.map(\.id) == ["b1"], "the kept books are gone")
    }

    /// The answer taken over last is the second library's, but its books
    /// left the screen for the kept ones of the first.
    @Test("the kept books of the first library do not stand for the second after a way back and forth without the server")
    func theKeptBooksDoNotStandForTheSecond() async throws {
        let (model, provider) = try await Self.afterABrokenLoadOfTheSecond(in: OwnDatabase.make())
        provider.listFailure = ListNotRead()
        AppStorageKeys.set("one", for: AppStorageKeys.selectedLibraryId)
        await model.loadLibrary()
        #expect(Self.books(model) == ["b1"], "the precondition: the kept books stand")
        AppStorageKeys.set("two", for: AppStorageKeys.selectedLibraryId)
        await model.loadLibrary()
        #expect(Self.books(model).isEmpty, "the books of the first library stand under the second")
    }

    /// The server no longer lists the chosen library, so the load took its
    /// first one. The choice stays, and the next start is offline.
    @Test("books loaded in place of a library the server does not have stand at the next start too")
    func theLibraryInPlaceStands() async throws {
        AppStorageKeys.set("gone", for: AppStorageKeys.selectedLibraryId)
        let provider = MockProvider()
        provider.itemsByLibrary = ["one": [Self.item("b1")]]
        let database = OwnDatabase.make()
        let first = LibraryViewModel(provider: provider, database: database)
        await first.loadLibrary()
        await first._testAwaitCacheWrite()
        #expect(shown(first) == ["b1"], "the precondition: the load took the library the server has")

        provider.listFailure = ListNotRead()
        let next = LibraryViewModel(provider: provider, database: database)
        await next.showCachedLibraryIfAvailable()
        #expect(shown(next) == ["b1"], "the start hides the books the app loads")
        await next.loadLibrary()
        #expect(shown(next) == ["b1"], "a failed load hides the books the app loads")
    }

    @Test("an empty answer of a library whose kept books are not shown leaves them stored")
    func anEmptyAnswerIsHeldOverBooksNotShown() async throws {
        AppStorageKeys.set("two", for: AppStorageKeys.selectedLibraryId)
        let database = OwnDatabase.make()
        try await Self.keep(["b1", "b2"], of: "one", in: database)
        let provider = MockProvider()
        provider.itemsByLibrary = ["one": [], "two": []]
        let model = LibraryViewModel(provider: provider, database: database)
        await model.showCachedLibraryIfAvailable()
        #expect(shown(model).isEmpty, "the precondition: the kept books are not shown")
        AppStorageKeys.set("one", for: AppStorageKeys.selectedLibraryId)
        await model.loadLibrary()
        await model._testAwaitCacheWrite()
        #expect(try await Self.kept(in: database)?.items.map(\.id) == ["b1", "b2"], "the empty answer took the kept books")
    }
}
#endif
