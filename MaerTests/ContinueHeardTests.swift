// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Whether a started title counts as heard has one answer for every class
/// of Keep Listening (`ContinueSources.heard`): a book, a catalogue work, a
/// local file and an episode of a show nobody follows. The played rule is
/// asked every time, so a title marked as heard leaves also when its entry
/// carries no duration.
struct ContinueHeardTests {
    private let now = 1_800_000_000_000.0

    @Test("a title marked as heard leaves, with or without a duration in its entry")
    func markedLeaves() {
        #expect(ContinueSources.heard("lv:book", stored: [ProgressMark.playedSentinel, now], otherDuration: 0).isHeard)
        #expect(ContinueSources.heard("lv:book", stored: [1_795, now], otherDuration: 1_800).isHeard)
        #expect(!ContinueSources.heard("lv:book", stored: [600, now], otherDuration: 0).isHeard,
                "a length nobody knows tells no end")
        #expect(ContinueSources.heard("lv:book", stored: [600, now, 900], otherDuration: 1_800).duration == 900,
                "the duration in the entry comes first")
    }

    @Test("a book marked as heard without a duration leaves Keep Listening")
    func bookLeaves() {
        let positions: [String: [Double]] = [
            "lv:heard": [ProgressMark.playedSentinel, now],
            "lv:midway": [600, now - 1_000],
        ]
        #expect(ContinueSources.started(positions: positions, serverKnows: []).map(\.id) == ["lv:midway"])
    }

    @Test("a book and an episode leave the row by the same answer", arguments: [
        [ProgressMark.playedSentinel, 1.0], [1_795, 1.0, 1_800], [600, 1.0, 1_800], [600, 1.0], [899, 1.0, 900],
    ])
    func oneAnswer(stored: [Double]) {
        #expect(ContinueSources.started(positions: ["lv:title": stored], serverKnows: []).isEmpty
                == ContinueSources.heard("lv:title", stored: stored, otherDuration: 0).isHeard,
                "the books ask another answer")
        #expect(ContinueSources.startedEpisodes(positions: ["rss:feed:title": stored], episodeIsFollowed: { _ in false }).isEmpty
                == ContinueSources.heard("rss:feed:title", stored: stored, otherDuration: 0).isHeard,
                "the episodes ask another answer")
    }
}
#endif
