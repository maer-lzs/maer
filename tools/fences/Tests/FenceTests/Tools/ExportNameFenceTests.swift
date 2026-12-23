// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// The name of an export is a literal only beside the folder of exports: today's
    /// name once, and the name an earlier build wrote once more, because it must
    /// not move with today's.
    @Suite struct ExportNameFenceTests {
        static let stock: [String: (count: Int, reason: String)] = [
            "LocalAddress.swift": (2, "today's name, and the name of an earlier build that the start clears"),
        ]

        @Test("the name of an export stands as a literal only beside the folder of exports")
        func theLiteralStaysInLocalAddress() throws {
            try Fence.stock(Tree.shared.sources(), Self.stock.mapValues(\.count), offenders: [
                .planted("folder.appendingPathComponent(\"maer-subscriptions.opml\")"),
                .planted("folder.appendingPathComponent(\"other.opml\")"),
                Tree.shared.file("Sources/Views/LocalAddress.swift")
                    .replacing("oldExportName = \"maer-subscriptions.opml\"", with: "oldExportName = exportName"),
            ]) { $0.count(of: ".opml\"") }
        }
    }
}
