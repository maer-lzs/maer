// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
@testable import Maer

/// A deliberate Play starts an episode from the beginning only at its TRUE
/// end. Within the person's tail the episode SHOWS as played, and the
/// last minute must still be playable from where it stands: a restart there
/// wrote 0 and sent it to every device.
@MainActor
@Suite(.ownStores)
struct PlayRestartAtTrueEndTests {
    private static let duration: Double = 3_600

    private static func episode(_ id: String) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(
            metadata: LibraryItemMetadata(title: "Folge", authorName: nil, narratorName: nil, seriesName: nil,
                                          genres: nil, publishedYear: nil, description: nil),
            duration: duration, chapters: nil, tracks: nil), addedAt: nil)
    }

    private static var now: Double { Date().timeIntervalSince1970 * 1000 }

    @Test("position 59:00 of 60:00, threshold 60 s: play resumes and writes nothing")
    func withinTheTailPlayResumes() {
        let id = "rss:play-tail:\(UUID().uuidString)"
        let entry = [3_540, Self.now, Self.duration]
        ListeningStore.store(id, entry: entry)
        // The precondition, assured: with a tail of 60 s the row SHOWS this
        // episode as played. Without that the case would measure nothing.
        #expect(ProgressMark.state(stored: entry, currentDuration: Self.duration, tail: 60) == .played,
                "the row must show the episode as played")

        #expect(!podcastRestartsOnPlay(Self.episode(id)), "a Play within the tail restarts at 0")
        #expect(ListeningStore.backup(id) == entry, "asking wrote something")
    }

    @Test("true end: play starts from the beginning as before")
    func atTheTrueEndPlayRestarts() {
        let id = "rss:play-end:\(UUID().uuidString)"
        ListeningStore.store(id, entry: [Self.duration, Self.now, Self.duration])
        #expect(podcastRestartsOnPlay(Self.episode(id)), "a finished episode no longer restarts")
    }

    @Test("marked as played (mark without duration): play starts from the beginning as before")
    func theMarkedPlayedSentinelRestarts() {
        let id = "rss:play-mark:\(UUID().uuidString)"
        ListeningStore.store(id, entry: [ProgressMark.playedSentinel, Self.now])
        #expect(podcastRestartsOnPlay(Self.episode(id)), "a marked episode no longer restarts")
    }

    @Test("untouched and half played: play resumes")
    func unplayedAndHalfHeardResume() {
        let half = "rss:play-half:\(UUID().uuidString)"
        ListeningStore.store(half, entry: [1_800, Self.now, Self.duration])
        #expect(!podcastRestartsOnPlay(Self.episode(half)), "a half-heard episode restarts")
        #expect(!podcastRestartsOnPlay(Self.episode("rss:play-none:\(UUID().uuidString)")),
                "an untouched episode restarts")
    }

    // MARK: - Fence: no view decides a restart from what it shows

}
