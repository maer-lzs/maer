// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The marks at the top right of a large card stand as far from its edges
/// as the pill and the ring at the bottom: one inset for every corner of
/// both cards.
@MainActor
struct CardCornerInsetTests {
    static func source(_ path: String) throws -> String {
        try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8)
    }

    static func count(_ text: String, _ part: String) -> Int {
        text.components(separatedBy: part).count - 1
    }

    @Test("the corners of a large card share one inset, the marks' own padding included")
    func theCardCornersShareOneInset() {
        #expect(CardMetrics.cornerInset == 12)
        #expect(CardMarks.edgePadding + CoverMarkSize.inset(.tile) == CardMetrics.cornerInset)
    }

    @Test("both cards take the rule for the pill and the ring, the marks lay it themselves", .needsTheSources)
    func bothCardsTakeTheRule() throws {
        let book = try Self.source("Sources/Views/BookFeaturedCard.swift")
        let podcast = try Self.source("Sources/Views/Podcasts/PodcastComponents.swift")
        #expect(Self.count(book, ".padding(12)") == 0)
        // The show badge inside the episode card's cover keeps its number.
        #expect(Self.count(podcast, ".padding(12)") == 1)
        #expect(podcast.contains("stroke(.white.opacity(0.6), lineWidth: 1))\n                .padding(12)"))
        for text in [book, podcast] {
            #expect(text.contains("infoPill.padding(CardMetrics.cornerInset)"))
            #expect(Self.count(text, ".padding(CardMetrics.cornerInset)") == 2)
            #expect(text.contains("CardMarks(itemId:"))
        }
        let marks = try Self.source("Sources/Views/CardDownloadBadge.swift")
        #expect(marks.contains(".padding(Self.edgePadding)"))
        #expect(marks.contains("CardMetrics.cornerInset - CoverMarkSize.inset(.tile)"))
    }

    @Test("the inventory row of the card corners names the inset", .needsTheSources)
    func theInventoryNamesTheInset() throws {
        let rows = try Self.source("docs/components.md").split(separator: "\n").map(String.init)
        let row = try #require(rows.first { $0.hasPrefix("| `CardDownloadBadge` · `CardMarks`") })
        #expect(row.contains("`CardMetrics.cornerInset`"))
        #expect(row.contains("`CardMarks.edgePadding`"))
    }
}
#endif
