// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Every tile of a mixed row says its kind, and nothing blocks the
    /// finger alone.
    @Suite struct MixedRowFenceTests {
        /// How many tile branches each file marks; the callers of a mixer
        /// ARE the mixed rows. A new caller is a new mixed row and stands
        /// here with its marks.
        static let marks: [String: (count: Int, reason: String)] = [
            "Sources/Views/MixedMediaPage.swift": (10, "Continue card 2, Recently Added tile 2, Listen Again page 4, the continue page's tile 2"),
            "Sources/Views/HomeView.swift": (7, "Listen Again row 4 (album, catalogue title, own list, station), Rediscover tile 3"),
            "Sources/Views/CatalogMixRow.swift": (1, "the feed tile, marked in the Browse row only"),
            "Sources/Views/CatalogItemTile.swift": (1, "the catalog tile, marked where a mixed row hands its kind"),
            "Sources/Views/BrowseRow.swift": (2, "recommended show and free-music title, where the row mixes kinds"),
        ]

        static let mixers: [String: (callers: [String: Int], reason: String)] = [
            "HomeSections.continueRanking(": (["Sources/Views/HomeView.swift": 1], "Keep Listening, row and page ids"),
            "HomeSections.byRecency(": (["Sources/ViewModels/SharedRows.swift": 2], "the car's cover row, which the system draws, and the car's Continue of the podcasts, episodes only"),
            "RecentlyPlayedRow.merged(": (["Sources/ViewModels/SharedRows.swift": 2], "Listen Again for Start, its page and the car; the music tab's row holds music only"),
            "BrowseMix.interleave(": (["Sources/Views/HomeView.swift": 1, "Sources/Views/BrowseRow.swift": 1], "the Browse row of Start and of a tab"),
            "computeRediscover(": (["Sources/Views/HomeView.swift": 1], "Rediscover, row and pool"),
            "CatalogMix.tiles(for: .home": (["Sources/Views/HomeView.swift": 1], "feeds and catalogs on Start"),
            "marksKind: marksKinds": (["Sources/Views/BrowseRow.swift": 1], "the catalog tile marks its kind only where the row mixes kinds"),
        ]

        static func callers(_ mixer: String, _ files: [TreeFile]) -> [String: Int] {
            Dictionary(uniqueKeysWithValues: files.compactMap { file in
                let lines = file.codeLines.filter { $0.contains(mixer) && !$0.contains("func ") }.count
                return lines > 0 ? (file.path, lines) : nil
            })
        }

        @Test("every mixed row marks the kind per tile, and every caller of a mixer stands in the stock")
        func everyMixedRowMarksItsTiles() throws {
            let files = try Tree.shared.sources()
            let row = try files.at("Sources/Views/BrowseRow.swift")
            Fence.wholeSet(files, offenders: [row.replacing(".stackedKind(", with: ".plainKind("),
                                              TreeFile(path: "Sources/Views/X.swift", text: "let row = BrowseMix.interleave(shares)")]) { files in
                let marked = Dictionary(uniqueKeysWithValues: files.compactMap { file in
                    let count = file.code.components(separatedBy: ".stackedKind(").count - 1
                    return count > 0 ? (file.path, count) : nil
                })
                return StockDrift.findings(counts: marked, stock: Self.marks.mapValues(\.count)).map { "kind marks: \($0)" }
                    + Self.mixers.keys.sorted().flatMap { mixer in
                        StockDrift.findings(counts: Self.callers(mixer, files), stock: Self.mixers[mixer]?.callers ?? [:]).map { "\(mixer) \($0)" }
                    }
            }
        }

        /// Files that block the finger alone, how often, and why. Everywhere
        /// else a view that takes no input takes `takesInput(_:)`, which
        /// closes the accessibility tree too.
        static let fingerOnly: [String: (count: Int, reason: String)] = [
            "Sources/Views/RefreshActivityPill.swift": (1, "a status pill over the content: touches pass through, VoiceOver reads it"),
            "Sources/Views/KindGlyph.swift": (1, "a glyph over artwork: touches reach the tile below, its label is read"),
            "Sources/Views/CoverGlyphStack.swift": (1, "the state marks over a cover: touches reach the tile below, each label is read"),
            "Sources/Views/TabContentLayout.swift": (1, "a placeholder row, hidden from the accessibility tree at its root"),
            "Sources/Views/LibraryView.swift": (1, "the body of the grip `takesInput(_:)` itself"),
        ]

        @Test("whoever blocks the finger blocks accessibility too, except for pure decoration with a reason")
        func noViewBlocksTheFingerAlone() throws {
            let files = try Tree.shared.sources()
            let library = try files.at("Sources/Views/LibraryView.swift")
            Fence.wholeSet(files, offenders: [TreeFile(path: "Sources/Views/X.swift", text: "Text(\"x\").allowsHitTesting(false)"),
                                              library.replacing("allowsHitTesting(takes)", with: "allowsHitTesting(false)")]) { files in
                let counts = Dictionary(uniqueKeysWithValues: files.compactMap { file in
                    let count = file.code.components(separatedBy: "allowsHitTesting(").count - 1
                    return count > 0 ? (file.path, count) : nil
                })
                let grip = files.filter { $0.path.hasSuffix("/LibraryView.swift") && !$0.code.contains("allowsHitTesting(takes)") }
                return StockDrift.findings(counts: counts, stock: Self.fingerOnly.mapValues(\.count))
                    + grip.map { "\($0.path) blocks the finger outside the grip" }
            }
        }
    }
}
