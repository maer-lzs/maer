// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The library sorted by series twice, with the same comparison written
/// out in two places, and descending reversed the whole list: the volumes
/// of a series came last to first, and the books without a series moved
/// to the top. Descending turns the series around, nothing else.
struct SeriesOrderTests {
    private func before(_ a: (String?, String), _ b: (String?, String), ascending: Bool) -> Bool {
        LibraryViewModel.seriesOrder(a.0, a.1, b.0, b.1, ascending: ascending)
    }

    @Test("ascending: series by name and volume, books without a series at the end by title")
    func ascending() {
        #expect(before(("Alpha #2", "x"), ("Alpha #10", "y"), ascending: true))
        #expect(before(("Alpha #1", "x"), ("Beta #1", "y"), ascending: true))
        #expect(before(("Beta #1", "x"), (nil, "a"), ascending: true))
        #expect(before((nil, "a"), (nil, "b"), ascending: true))
    }

    @Test("descending turns the series around and keeps the volumes and the books without a series")
    func descending() {
        #expect(before(("Beta #1", "x"), ("Alpha #1", "y"), ascending: false), "the series are not turned around")
        #expect(before(("Alpha #1", "x"), ("Alpha #2", "y"), ascending: false), "the volumes came last to first")
        #expect(before(("Alpha #1", "x"), (nil, "a"), ascending: false), "the books without a series moved to the top")
        #expect(before((nil, "a"), (nil, "b"), ascending: false))
    }

    @Test("both places sort by the one order and turn no series list around afterwards", .needsTheSources)
    func onePlace() throws {
        let model = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/LibraryViewModel.swift"))
        #expect(model.components(separatedBy: "seriesOrder(a.item.media?.metadata?.seriesName, a.item.title,").count - 1 == 2)
        #expect(!model.contains("sortedAll.reversed()"))
    }
}
#endif
