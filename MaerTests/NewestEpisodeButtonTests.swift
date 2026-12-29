// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The button „Newest episode“ of a show's page (`PodcastEpisodeOrder.newestToHear`).
struct NewestEpisodeButtonTests {
    private func show(_ dates: [(String, Double)]) -> PodcastShow {
        PodcastShow(id: "feed:newest", title: "Show", author: nil, artworkURL: nil, description: nil, feedURL: "https://feed.example/rss",
                    episodes: dates.map { PodcastEpisode(guid: $0.0, title: $0.0, audioURL: "https://feed.example/\($0.0).mp3", pubDate: $0.1, duration: 600) })
    }

    @Test("it is the newest by its date, wherever the feed names it, and gone once that one is heard, though older ones wait")
    func theNewestByDate() {
        let show = show([("old", 100), ("newest", 300), ("middle", 200)])
        #expect(PodcastEpisodeOrder.newestToHear(show) { _ in false }?.title == "newest")
        #expect(PodcastEpisodeOrder.newestToHear(show) { $0.title == "middle" }?.title == "newest")
        #expect(PodcastEpisodeOrder.newestToHear(show) { $0.title == "newest" } == nil)
        #expect(PodcastEpisodeOrder.newestToHear(self.show([])) { _ in false } == nil)
    }
}
#endif
