// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The queue of bookmarks keeps what it holds: a write that does not
/// encode writes nothing, and a bookmark shows once.
struct BookmarkQueueKeepsTests {
    @Test("a bookmark refused and still waiting shows once")
    func aBookmarkShowsOnce() {
        let made = BookmarkQueue.Operation.create(itemId: "b", time: 10, title: "Kapitel")
        let shown = BookmarkQueue.shown(cached: [], pending: [made], refused: [made], itemId: "b")
        #expect(shown.count == 1, "the same bookmark stands \(shown.count) times")
        let other = BookmarkQueue.Operation.create(itemId: "b", time: 40, title: "Andere")
        #expect(BookmarkQueue.shown(cached: [], pending: [other], refused: [made], itemId: "b").count == 2)
    }

    @Test("the queue never writes the result of an encode that did not succeed", .needsTheSources)
    func noFailedEncodeIsWritten() throws {
        let text = try FetchAnswerTests.squeezedSource("Sources/Networking/BookmarkQueue.swift")
        #expect(!text.contains("AppStorageKeys.set(try?"), "a failed encode writes nil and empties the stored list")
    }
}
#endif
