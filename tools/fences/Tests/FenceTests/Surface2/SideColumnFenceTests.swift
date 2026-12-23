// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The side column is built once: one capsule, one round button, their
    /// measure, spacing and material in `SideColumnStyle`.
    @Suite struct SideColumnFenceTests {
        private static let bar = "Sources/Views/MediaTabBar.swift"

        @Test("only the two parts and the playback bar beside them wear the column's glass; the tab bar and the player take the capsule")
        func theColumnIsBuiltOnce() throws {
            Fence.wholeSet(try Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Views/X.swift", text: ".modifier(AdaptiveGlassBackground(shape: Circle(), tier: .sideColumn))"),
                TreeFile(path: "Sources/Views/X.swift", text: ".modifier(AdaptiveGlassBackground(shape: Circle(), tier: SideColumnStyle.tier))"),
                TreeFile(path: Self.bar, text: "VStack { cells }"),
            ]) { files in
                StockDrift.findings(counts: passages("SideColumnStyle.tier", in: files),
                                    stock: ["Sources/Views/SideColumnParts.swift": 2, "Sources/Views/MiniPlayerBar.swift": 1])
                    + StockDrift.findings(counts: passages("tier: .sideColumn", in: files), stock: [:])
                    + StockDrift.findings(counts: passages("SideCapsule {", in: files), stock: [Self.bar: 1, "Sources/Views/PlayerView.swift": 1])
            }
        }

        @Test("the bar and the column keep no measure of their own")
        func theMeasures() throws {
            let bar = try Tree.shared.file(Self.bar)
            Fence.eachFile([bar], offenders: [bar.replacing("SideColumnStyle.pillGap", with: "5"), bar.appending("\nstatic let gap: CGFloat = 4")]) { file in
                var found = ["CGFloat = 5", "CGFloat = 4"].filter { file.code.contains($0) }.map { "a measure of its own: \($0)" }
                if passages("pillGap = SideColumnStyle.pillGap", in: [file])[file.path] != 2 { found.append("the pill gap does not come from the column's style") }
                return found
            }
        }
    }
}
