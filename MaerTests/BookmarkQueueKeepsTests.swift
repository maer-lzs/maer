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
@MainActor
struct BookmarkQueueKeepsTests {
    @Test("a bookmark refused and still waiting shows once")
    func aBookmarkShowsOnce() {
        let made = BookmarkQueue.Operation.create(itemId: "b", time: 10, title: "Kapitel")
        let shown = BookmarkQueue.shown(cached: [], pending: [made], refused: [made], itemId: "b")
        #expect(shown.count == 1, "the same bookmark stands \(shown.count) times")
        let other = BookmarkQueue.Operation.create(itemId: "b", time: 40, title: "Andere")
        #expect(BookmarkQueue.shown(cached: [], pending: [other], refused: [made], itemId: "b").count == 2)
    }

    @Test("a bookmark that does not encode leaves the stored queue as it stands")
    func noFailedEncodeIsWritten() {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        let kept = BookmarkQueue.Operation.create(itemId: "b", time: 10, title: "kept")
        rig.queue.enqueue(kept)
        // JSON has no form for a time that is no number.
        rig.queue.enqueue(.create(itemId: "b", time: .nan, title: "broken"))
        #expect(rig.queue.pendingOps() == [kept], "a failed encode emptied the stored queue")
    }
}
#endif
