// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The fourth source of Keep Listening: an episode heard of a show nobody
/// follows (browsed, or a radio play from a feed of the catalogue) stands
/// there like a server book, a local file and a catalogue work. An episode
/// of a followed show comes the way it always came (`nextUp`), so it stands
/// once, also after its show is followed later.
struct ContinueBrowsedEpisodeTests {
    private let now = 1_800_000_000_000.0

    @Test("an episode of a show nobody follows stands in the collection; one of a followed show does not")
    func browsedEpisode() {
        let browsed = "rss:feedA:ep1"
        let radioPlay = "rss:ardhoerspiel:ep7"
        let followed = "rss:feedB:ep2"
        let positions: [String: [Double]] = [
            browsed: [600, now],
            radioPlay: [900, now - 1_000],
            followed: [300, now - 2_000],
        ]
        let ids = ContinueSources.startedEpisodes(positions: positions,
                                                  episodeIsFollowed: { $0.hasPrefix("rss:feedB:") }).map(\.id)
        #expect(ids == [browsed, radioPlay], "\(ids)")
        // Never among the books: the books tab and the preload read those.
        #expect(ContinueSources.started(positions: positions, serverKnows: []).isEmpty)
    }

    @Test("a tap of a few seconds is no episode begun")
    func edges() {
        let positions: [String: [Double]] = ["rss:feedA:short": [10, now], "lv:book": [600, now]]
        #expect(ContinueSources.startedEpisodes(positions: positions, episodeIsFollowed: { _ in false }).isEmpty)
    }

    /// An entry carries a duration only when the player knew one while it
    /// was written (`ProgressMark.entry`). Without it, a heard episode must
    /// still leave: marked as heard (the sentinel needs no duration), or at
    /// its end by the duration the feed states. Only an episode whose length
    /// nobody knows stays, because nothing can tell its end.
    @Test("an episode without a stored duration leaves when heard")
    func heardWithoutStoredDuration() {
        let positions: [String: [Double]] = [
            "rss:feedA:marked": [ProgressMark.playedSentinel, now],
            "rss:feedA:atEnd": [1_795, now - 1_000],
            "rss:feedA:midway": [600, now - 2_000],
            "rss:feedA:unknown": [600, now - 3_000],
        ]
        let feed: [String: Double] = ["rss:feedA:atEnd": 1_800, "rss:feedA:midway": 1_800]
        let started = ContinueSources.startedEpisodes(positions: positions, episodeIsFollowed: { _ in false },
                                                      feedDuration: { feed[$0] ?? 0 })
        #expect(started.map(\.id) == ["rss:feedA:midway", "rss:feedA:unknown"], "\(started.map(\.id))")
        #expect(started.first?.duration == 1_800, "the feed's duration is the episode's when the entry has none")
    }

    @Test("the rows hand the feed's duration to the rule", .needsTheSources)
    func theRowsHandTheDuration() throws {
        let rows = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/ViewModels/SharedRows.swift"), encoding: .utf8))
        #expect(rows.contains("feedDuration: {"))
    }

    @Test("the episode stream takes the browsed episodes, each once", .needsTheSources) @MainActor
    func theStreamTakesThem() throws {
        func item(_ id: String) -> LibraryItem { LibraryItem(id: id, media: nil, addedAt: nil) }
        let streams = SharedRows.continueStreams(books: [], episodes: [item("rss:feedB:ep2")], hidden: [:],
                                                 browsed: [item("rss:feedA:ep1"), item("rss:feedB:ep2")])
        #expect(streams.episodes.map(\.id) == ["rss:feedB:ep2", "rss:feedA:ep1"])
        let rows = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/ViewModels/SharedRows.swift"), encoding: .utf8))
        #expect(rows.contains("episodeIsFollowed: { episodeIsFollowed($0, feeds: feeds, owned: owned) }"))
        let sources = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/Models/ContinueSources.swift"), encoding: .utf8))
        #expect(sources.contains("static func startedEpisodes(positions:"), "the fourth class lives outside the one collection")
    }
}
#endif
