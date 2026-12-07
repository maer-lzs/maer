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
struct BookmarkRefusedTests {
    private let refused: BookmarkQueue.Operation = .create(itemId: "book", time: 10, title: "Kept")
    private let other: BookmarkQueue.Operation = .create(itemId: "book", time: 20, title: "Sent")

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

    @Test("the flush keeps the refused first, then writes the queue, and asks the rules", .needsTheSources)
    func theFlushKeepsBeforeItSaves() throws {
        let queue = try FetchAnswerTests.squeezedSource("Sources/Networking/BookmarkQueue.swift")
        let keep = try #require(queue.range(of: "keepRefused(refused)"), "the keeping is gone")
        let save = try #require(queue.range(of: "save(Self.pendingAfterFlush("), "the flush does not ask the rule of the queue")
        #expect(keep.lowerBound < save.lowerBound, "the queue is written before the refused are kept")
        #expect(queue.contains("Self.toSend("), "the flush sends what is already kept as refused")
        #expect(queue.contains("Self.shown("), "the sheet's list does not ask the rule")
        #expect(try FetchAnswerTests.squeezedSource("Sources/Views/BookmarksSheet.swift").contains("forgetRefused("),
                "the sheet's delete does not know refused bookmarks")
    }
}
#endif
