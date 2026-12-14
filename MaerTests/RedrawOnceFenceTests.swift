// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Work a view did more than once per drawing, once now: the streak, the
/// bars of an album, the split of the paid and free shows, the titles of
/// the feeds of a gpodder conflict.
struct RedrawOnceFenceTests {
    private static func text(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent(path)))
    }

    @Test("Fence: the statistics ask the streak once per drawing", .needsTheSources)
    func theStreakOnce() throws {
        let stats = try Self.text("Sources/Views/StatsView.swift")
        #expect(stats.components(separatedBy: "currentStreak()").count - 1 == 1, "the streak is counted twice per drawing")
    }

    @Test("Fence: an album reads the bars of its tracks once per drawing, not twice per row", .needsTheSources)
    func theBarsOnce() throws {
        let album = try Self.text("Sources/Views/Music/MusicAlbumView.swift")
        #expect(!album.contains("popularity.indices") && album.contains("let bars = popularity"),
                "the bars are counted twice for every row")
    }

    @Test("Fence: the paid and the free shows are split once per drawing", .needsTheSources)
    func theSplitOnce() throws {
        let section = try Self.text("Sources/Views/Podcasts/PremiumFeedsSection.swift")
        #expect(!section.contains("private var premiumShows") && !section.contains("private var freeShows")
                && section.components(separatedBy: "= splitShows()").count - 1 == 1,
                "the shows are filtered again at every read")
    }

    @Test("Fence: the conflict page finds the titles of its feeds in one table per drawing", .needsTheSources)
    func theTitlesOnce() throws {
        let page = try Self.text("Sources/Views/GPodderConflictResolutionView.swift")
        let name = page.components(separatedBy: "func displayName(").dropFirst().first?
            .components(separatedBy: "\n    }").first ?? ""
        #expect(!name.isEmpty && !name.contains("normalizeFeedURL("), "every row searches all subscriptions")
    }
}
#endif
