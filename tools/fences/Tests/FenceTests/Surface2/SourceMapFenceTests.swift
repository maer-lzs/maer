// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The map of the areas is one card with three hosts.
    @Suite struct SourceMapFenceTests {
        /// STOCK WITHOUT SINGLE REASONS: the three pages that show the card.
        private static let hosts = ["Sources/Views/SetupView.swift": 1, "Sources/Views/SettingsView.swift": 1, "Sources/Views/NextStepsView.swift": 1]
        private static let card = "Sources/Views/SourceMapCard.swift"

        @Test("setup, settings and next steps show the same card, and each hands it a reader, not a stand read once")
        func theHosts() throws {
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Views/SetupView.swift", text: "Section { }"),
                TreeFile(path: "Sources/Views/SetupView.swift", text: "let now = SourceMapFacts.current\nSourceMapCard(facts: { now }) { area in }"),
                TreeFile(path: "Sources/Views/X.swift", text: "SourceMapCard(facts: { .current }) { area in }"),
                TreeFile(path: "Sources/Views/X.swift", text: "private struct SourceMapCard: View {}"),
            ]) { files in
                StockDrift.findings(counts: passages("SourceMapCard(", in: files), stock: Self.hosts)
                    + StockDrift.findings(counts: passages("SourceMapCard(facts: { .current })", in: files), stock: Self.hosts)
                    + StockDrift.findings(counts: passages("struct SourceMapCard:", in: files), stock: [Self.card: 1])
            }
        }

        /// A switch on the card would write past the one path of the rows
        /// (`AppRows.setVisible`).
        @Test("the card carries no switch of an area")
        func noAreaToggleOnTheCard() throws {
            let card = try Tree.shared.file(Self.card)
            Fence.eachFile([card], offenders: [
                card.appending("\n.accessibilityIdentifier(\"books-librivox-toggle\")"),
                card.appending("\n.accessibilityIdentifier(\"music-old-records-toggle\")"),
            ]) { file in
                file.code.ranges(of: #/accessibilityIdentifier\("(?:books|music)-[a-z-]+-toggle"\)/#).map { "a switch: \(file.code[$0])" }
            }
        }
    }
}
