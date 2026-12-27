// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The library skips a write whose state the rows already hold. Only a write
/// that landed counts as written: one that found the rows closed is tried
/// again for the same state. Whatever differs is written, not only a new book.
@MainActor
struct LibraryRowsRetryTests {
    @Test("a state whose write found the rows closed is written at the next save; only a landed write counts as written")
    func onlyALandedWriteCounts() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        // The folder of the database is missing, so the rows do not open.
        let folder = own.file("later")
        let database = MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path)
        let model = LibraryViewModel(provider: MockProvider(), database: database)
        model.entries = [LibraryEntry(item: Self.item("b1"), progress: nil)]
        model._testPersistCache()
        await model._testAwaitCacheWrite()
        try #require(!database.isOpen, "the precondition: the rows did not open")

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        model._testPersistCache()
        await model._testAwaitCacheWrite()
        let rows = try await LibraryRowStore(connection: try database.connection())
        #expect(try await rows.loadAllCounted().cache?.items.map(\.id) == ["b1"], "the same state was not written again")
    }

    /// The same book with the same moment it was added, edited on the server.
    static let edits: [LibraryEntry] = [
        LibraryEntry(item: item("b1", title: "New name"), progress: progress()),
        LibraryEntry(item: item("b1", author: "New author"), progress: progress()),
        LibraryEntry(item: item("b1", series: "New series"), progress: progress()),
        LibraryEntry(item: item("b1", duration: 200), progress: progress()),
        LibraryEntry(item: item("b1"), progress: progress(withinTail: true)),
    ]

    @Test("a book edited on the server is written: name, author, series, length, and a progress judged anew", arguments: 0..<5)
    func anEditedBookIsWritten(edit: Int) async throws {
        let database = OwnDatabase.make()
        let model = LibraryViewModel(provider: MockProvider(), database: database)
        model.entries = [LibraryEntry(item: Self.item("b1"), progress: Self.progress())]
        model._testPersistCache()
        await model._testAwaitCacheWrite()
        let rows = try await LibraryRowStore(connection: try database.connection())
        #expect(try await rows.loadAllCounted().cache?.items == [Self.item("b1")], "the precondition: the first state landed")

        let edited = Self.edits[edit]
        model.entries = [edited]
        model._testPersistCache()
        await model._testAwaitCacheWrite()
        let held = try await rows.loadAllCounted().cache
        #expect(held?.items == [edited.item], "the rows keep the book as it was before the edit")
        #expect(held?.progress["b1"] == edited.progress, "the rows keep the progress as it was judged before")
    }

    @Test("a state the rows hold is not written again")
    func aHeldStateIsNotWritten() async throws {
        let model = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        var writes = 0
        model.testBeforeRowsWrite = { writes += 1 }
        for _ in 0..<2 {
            // Built anew each time, as a refresh decodes its answer.
            model.entries = [LibraryEntry(item: Self.item("b1"), progress: Self.progress())]
            model._testPersistCache()
            await model._testAwaitCacheWrite()
        }
        #expect(writes == 1, "the same state asked the rows \(writes) times")
    }

    private struct ListNotReadForTheWitness: Error {}

    @Test("a load that failed over shown books says why on the page and in the log, a cancelled one does not, and the books stay", .ownStores)
    func aFailedLoadOverShownBooksSpeaks() async throws {
        let provider = MockProvider()
        provider.items = [Self.item("b1")]
        let model = LibraryViewModel(provider: provider, database: OwnDatabase.make())
        await model.loadLibrary()
        await model._testAwaitCacheWrite()
        let stands = model.entries.contains { $0.id == "b1" }
        try #require(stands, "the precondition: the book stands")
        provider.listFailure = ListNotReadForTheWitness()
        let since = Date()
        await model.loadLibrary()
        #expect(model.entries.contains { $0.id == "b1" }, "the books are gone")
        #expect(model.errorMessage == ErrorSentence.of(ListNotReadForTheWitness()) && !model.isShowingOfflineCache, "the page says \(model.errorMessage ?? "nothing")")
        #expect(try AppLogLines.library(since: since, prefix: "LIBRARY load failed: ListNotReadForTheWitness").count == 1)
        provider.listFailure = CancellationError()
        await model.loadLibrary()
        #expect(model.entries.contains { $0.id == "b1" } && model.errorMessage == nil)
        #expect(try AppLogLines.library(since: since, prefix: "LIBRARY load failed: CancellationError").isEmpty, "a cancelled load reads as a failure")
    }

    @Test("what the page says beside the kept books ends with the next list, also with one that came without a load", .ownStores, arguments: [true, false])
    func theSentenceBesideTheBooksEnds(byLoad: Bool) async throws {
        let provider = MockProvider()
        provider.items = [Self.item("b1")]
        let model = LibraryViewModel(provider: provider, database: OwnDatabase.make())
        await model.loadLibrary()
        await model._testAwaitCacheWrite()
        provider.listFailure = ListNotReadForTheWitness()
        await model.loadLibrary()
        #expect(model.errorMessage != nil, "the page says nothing beside the kept books")

        provider.listFailure = nil
        if byLoad { await model.loadLibrary() } else { await model.refreshProgress() }
        #expect(model.errorMessage == nil && model.entries.map(\.id) == ["b1"], "the page still says \(model.errorMessage ?? "-")")
    }

    private static func item(_ id: String, title: String? = nil, author: String? = nil, series: String? = nil,
                             duration: Double = 100) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(
            metadata: LibraryItemMetadata(title: title ?? id, authorName: author, narratorName: nil, seriesName: series,
                                          genres: nil, publishedYear: nil, description: nil),
            duration: duration, chapters: nil, tracks: nil), addedAt: 1)
    }

    private static func progress(withinTail: Bool = false) -> BookProgress {
        BookProgress(fraction: 0.5, isFinished: false, lastUpdate: 1, currentTime: 50, withinTail: withinTail)
    }
}
#endif
