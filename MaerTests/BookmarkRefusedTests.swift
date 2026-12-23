// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A bookmark the server refused for good: seen in its book's sheet like
/// any other and deletable, and never lost between the two writes of a
/// flush.
@MainActor
struct BookmarkRefusedTests {
    private let refused: BookmarkQueue.Operation = .create(itemId: "book", time: 10, title: "Kept")
    private let other: BookmarkQueue.Operation = .create(itemId: "book", time: 20, title: "Sent")

    /// Settings that drop the writes of chosen keys, as a full or locked
    /// store does, and note the order of all writes.
    nonisolated private final class DroppingDefaults: UserDefaults {
        nonisolated(unsafe) var dropped: Set<String> = []
        nonisolated(unsafe) var writes: [String] = []
        override func set(_ value: Any?, forKey defaultName: String) {
            writes.append(defaultName)
            if !dropped.contains(defaultName) { super.set(value, forKey: defaultName) }
        }
    }

    /// A server that takes `other` and refuses `refused` for good.
    private final class RefusingProvider: AudioProvider {
        var asked: [Double] = []
        var providerId: String { "bookmark-refusing" }
        var keepsMarksOnDevice: Bool { false }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw APIError.http(404, "") }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {
            asked.append(time)
            if time == 10 { throw APIError.http(400, "") }
        }
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// Runs `body` with a queue over settings that can drop writes, both
    /// bookmarks queued.
    private func overDroppingDefaults(_ body: (BookmarkQueue, DroppingDefaults) async -> Void) async throws {
        let suite = "own-\(UUID().uuidString)"
        let defaults = try #require(DroppingDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rig = OwnBookmarkQueue(store: defaults)
        defer { rig.remove() }
        rig.queue.enqueue(refused)
        rig.queue.enqueue(other)
        defaults.writes = []
        await body(rig.queue, defaults)
    }

    @Test("a refused bookmark stands in its book's sheet like any other")
    func aRefusedBookmarkIsShown() {
        let shown = BookmarkQueue.shown(cached: [], pending: [], refused: [refused], itemId: "book")
        #expect(shown.map(\.time) == [10], "the refused bookmark is kept where no sheet reads it")
        #expect(BookmarkQueue.shown(cached: [], pending: [], refused: [refused], itemId: "other").isEmpty,
                "the precondition: another book shows none")
    }

    @Test("deleting a refused bookmark removes it on the device and sends nothing")
    func aRefusedBookmarkIsDeletable() {
        #expect(BookmarkQueue.withoutRefused([refused], itemId: "book", time: 10) == [],
                "a refused bookmark cannot be deleted")
        #expect(BookmarkQueue.withoutRefused([refused], itemId: "book", time: 30) == nil,
                "the precondition: a bookmark that was not refused is deleted on the server")
    }

    @Test("when keeping the refused fails, they stay queued instead of being lost")
    func aFailedKeepLosesNothing() {
        let after = BookmarkQueue.pendingAfterFlush(current: [refused, other], sent: [other], refused: [refused],
                                                    refusedKept: false)
        #expect(after == [refused], "the queue was written without the refused bookmark before it was kept")
        let kept = BookmarkQueue.pendingAfterFlush(current: [refused, other], sent: [other], refused: [refused],
                                                   refusedKept: true)
        #expect(kept.isEmpty)
    }

    @Test("when writing the queue fails after the refused were kept, they are not sent again")
    func aFailedSaveSendsNothingAgain() {
        #expect(BookmarkQueue.toSend(pending: [refused, other], refused: [refused]) == [other],
                "a kept refused bookmark is sent again")
    }

    @Test("a flush writes the refused down before the queue without them")
    func theFlushKeepsBeforeItSaves() async throws {
        try await overDroppingDefaults { queue, defaults in
            await queue.flush(provider: RefusingProvider())
            #expect(defaults.writes.filter { [AppStorageKeys.refusedBookmarkOps, AppStorageKeys.pendingBookmarkOps].contains($0) }
                    == [AppStorageKeys.refusedBookmarkOps, AppStorageKeys.pendingBookmarkOps])
            #expect(queue.refusedOps() == [refused])
            #expect(queue.pendingOps().isEmpty)
        }
    }

    @Test("a flush that cannot write the refused down keeps them queued")
    func aFlushThatCannotKeepLosesNothing() async throws {
        try await overDroppingDefaults { queue, defaults in
            defaults.dropped = [AppStorageKeys.refusedBookmarkOps]
            await queue.flush(provider: RefusingProvider())
            #expect(queue.refusedOps().isEmpty, "the precondition: the refused were not kept")
            #expect(queue.pendingOps() == [refused], "the refused bookmark is lost")
        }
    }

    @Test("a flush whose queue could not be written sends the refused once, and the next flush clears it")
    func aFlushThatCannotSaveSendsTheRefusedOnce() async throws {
        try await overDroppingDefaults { queue, defaults in
            let provider = RefusingProvider()
            defaults.dropped = [AppStorageKeys.pendingBookmarkOps]
            await queue.flush(provider: provider)
            #expect(queue.pendingOps() == [refused, other], "the precondition: the queue still holds both")
            defaults.dropped = []
            await queue.flush(provider: provider)
            #expect(provider.asked == [10, 20, 20], "a kept refused bookmark was sent again")
            #expect(queue.pendingOps().isEmpty)
        }
    }

    @Test("a refused bookmark stays in its book's list until it is deleted here, and the deletion sends nothing")
    func aRefusedBookmarkIsSeenAndDeletedOnTheDevice() async throws {
        try await overDroppingDefaults { queue, _ in
            await queue.flush(provider: RefusingProvider())
            #expect(queue.effectiveBookmarks(forItemId: "book").map(\.time) == [10])
            #expect(queue.forgetRefused(itemId: "book", time: 10))
            #expect(queue.effectiveBookmarks(forItemId: "book").isEmpty)
            #expect(queue.pendingOps().isEmpty, "the deletion waits for a server that never held the bookmark")
            #expect(!queue.forgetRefused(itemId: "book", time: 10), "nothing is left to delete")
        }
    }

    /// Stands beside the fence `BookmarkFences` until that one runs before a commit.
    @Test("the sheet's delete asks the refused bookmarks first", .needsTheSources)
    func theSheetsDeleteKnowsTheRefused() throws {
        #expect(try FetchAnswerTests.squeezedSource("Sources/Views/BookmarksSheet.swift").contains("forgetRefused("),
                "the sheet's delete does not know refused bookmarks")
    }
}
#endif
