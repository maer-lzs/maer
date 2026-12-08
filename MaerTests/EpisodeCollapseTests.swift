// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A long show page starts collapsed, so the similar shows below its
/// episodes are reached; a short one shows every episode without a button.
struct EpisodeCollapseTests {
    struct Episode: Identifiable, Equatable {
        let id: Int
    }

    static func episodes(_ count: Int) -> [Episode] { (1...count).map { Episode(id: $0) } }

    @Test("120 episodes collapsed: the first ten, and the list collapses")
    func aLongListCollapses() {
        let shown = EpisodeCollapse.shown(Self.episodes(120), expanded: false, limit: 10, playingId: nil)
        #expect(shown.map(\.id) == Array(1...10))
        #expect(EpisodeCollapse.collapses(count: 120, limit: 10))
    }

    @Test("120 episodes expanded: all of them")
    func anExpandedListShowsAll() {
        #expect(EpisodeCollapse.shown(Self.episodes(120), expanded: true, limit: 10, playingId: nil).count == 120)
    }

    @Test("12 episodes: all twelve, and no button")
    func twelveDoNotCollapse() {
        #expect(EpisodeCollapse.shown(Self.episodes(12), expanded: false, limit: 10, playingId: nil).count == 12)
        #expect(!EpisodeCollapse.collapses(count: 12, limit: 10))
    }

    @Test("13 episodes: the first ten, and the list collapses")
    func thirteenCollapse() {
        #expect(EpisodeCollapse.shown(Self.episodes(13), expanded: false, limit: 10, playingId: nil).map(\.id) == Array(1...10))
        #expect(EpisodeCollapse.collapses(count: 13, limit: 10))
    }

    @Test("the playing episode stands in the collapsed list, behind the first ten")
    func thePlayingEpisodeStays() {
        let shown = EpisodeCollapse.shown(Self.episodes(120), expanded: false, limit: 10, playingId: 40)
        #expect(shown.map(\.id) == Array(1...10) + [40])
        let early = EpisodeCollapse.shown(Self.episodes(120), expanded: false, limit: 10, playingId: 4)
        #expect(early.map(\.id) == Array(1...10), "a playing episode among the ten stands twice")
    }

    @Test("a wide page collapses to twenty")
    func aWidePageShowsTwenty() {
        #expect(EpisodeCollapse.regularLimit == 20 && EpisodeCollapse.compactLimit == 10)
        #expect(EpisodeCollapse.shown(Self.episodes(120), expanded: false, limit: EpisodeCollapse.regularLimit,
                                      playingId: nil).count == 20)
    }

    @Test("what stays: the sentence of an all-played list, the similar shows of any RSS show, the server's sections", .needsTheSources)
    func whatStays() throws {
        let page = try FetchAnswerTests.squeezedSource("Sources/Views/Podcasts/PodcastShowView.swift")
        #expect(page.contains("Text(\"All \\(sortedItems.count) episodes are played.\")"))
        #expect(page.contains("Button(\"Show all episodes\") { setUnplayedOnly(false) }"))
        #expect(page.contains("if let shown = liveShow, !isServerShow { SimilarShowsSection(show: shown,"))
        #expect(page.contains("Group { if isServerShow { availableSection } else { historySection } }"))
    }

    @Test("Fence: the show page takes its rows from the rule, the button below them, the similar shows after the list", .needsTheSources)
    func thePageAsksTheRule() throws {
        let page = try FetchAnswerTests.squeezedSource("Sources/Views/Podcasts/PodcastShowView.swift")
        #expect(page.contains("EpisodeCollapse.shown(visibleItems"), "the page shows every episode")
        #expect(page.contains("ShowMoreRow(expanded: $episodesExpanded"), "no button under the episodes")
        #expect(page.contains("String(localized: \"Show All (\\(visibleItems.count))\")"), "the button does not name the count")
        guard let rows = page.range(of: "EpisodeCollapse.shown("), let similar = page.range(of: "SimilarShowsSection(show:") else {
            Issue.record("the precondition: the page has its rows and its similar shows")
            return
        }
        #expect(rows.lowerBound < similar.lowerBound, "the similar shows stand above the episodes")
    }
}
#endif
