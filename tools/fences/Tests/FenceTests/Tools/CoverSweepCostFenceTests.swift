// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// The size of the cover cache means listing its whole folder and reading a
    /// size per file, 6.6 ms at two thousand covers against a frame of 16.7 ms.
    /// The question stands only where its answer is shown. Both names of the
    /// listing count: the one bound to the cover cache and the general one.
    @Suite struct CoverSweepCostFenceTests {
        static let stock: [String: (count: Int, reason: String)] = [
            "ImageCache.swift": (3, "the listing lives here: its declaration, its caller in the sweep, and the form bound to the cover cache, whose line carries both names"),
            "Artwork.swift": (2, "the door of the pictures hands it to the settings: its declaration and its body"),
            "SettingsView.swift": (2, "the settings show the number, once on appearing and once after emptying; there the answer is what is shown"),
        ]

        @Test("only who shows the answer asks for the size of the cache")
        func onlyTheSurfaceThatShowsItAsks() throws {
            let names = ["cacheSizeBytes", "directoryBytes"]
            try Fence.stock(Tree.shared.sources(), Self.stock.mapValues(\.count), offenders: [
                .planted("if cacheSizeBytes() > cap { sweep() }"), .planted("let n = ImageCache.directoryBytes(someDir)"),
            ]) { $0.lineCount(ofAny: names) }
        }
    }
}
