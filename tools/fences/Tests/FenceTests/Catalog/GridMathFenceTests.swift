// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The columns of a cover grid and the width of its cells are worked out
    /// in one place (`BookGridMetrics`); a page with a grid asks it.
    @Suite struct GridMathFenceTests {
        static let decisions: [OneDecision] = [
            OneDecision("BookGridMetrics.columnCount(", in: "Sources/Views/BookGridComponents.swift",
                        askedIn: ["Sources/Views/SearchScreen.swift": ["BookGridMetrics.columnCount(width: pageWidth)"]],
                        beside: [(#"\((?:Self\.)?minColumnWidth \+ "#, "max(Int((available + spacing) / (minColumnWidth + spacing)), 1)")]),
            OneDecision("BookGridMetrics.cellWidth(", in: "Sources/Views/BookGridComponents.swift",
                        askedIn: ["Sources/Views/SearchScreen.swift": ["BookGridMetrics.cellWidth(width: pageWidth)"]]),
        ]

        @Test("the search asks the one grid math of the books", arguments: decisions.indices)
        func theDecisions(_ index: Int) throws {
            try Fence.decision(Self.decisions[index], in: Tree.shared.sources())
        }
    }
}
