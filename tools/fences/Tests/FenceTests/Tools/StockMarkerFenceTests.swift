// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A stock that maps a name to a bare number says above itself that one
    /// sentence covers every entry; a stock whose entries differ carries a reason
    /// in each. Without that, a stock of one entry grows into one without
    /// reasons, and nobody writes the sentence then.
    @Suite struct StockMarkerFenceTests {
        static let marker = "STOCK WITHOUT SINGLE " + "REASONS:"
        private static let head = Pattern(#"^\s*(?:private )?static let \w+: \[String: Int\] = \[(?!:\])"#)

        static func bareStocks(in file: TreeFile) -> [String] {
            let lines = file.lines
            return lines.indices.filter { head.isFound(in: lines[$0]) }.filter { index in
                // The comment right above the stock, however long it is.
                let above = lines[..<index].reversed().prefix { $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                return !above.contains { $0.contains(marker) }
            }.map { "line \($0 + 1): \(lines[$0].prefix(60))" }
        }

        @Test("every stock of bare numbers stands under its marker")
        func everyStockStandsUnderItsMarker() throws {
            let bare = "    static let s: [String: " + "Int] = [\"A.swift\": 1]"
            try Fence.eachFile(Tree.shared.files(in: ["tools/fences/Tests"]),
                               offenders: [.planted(bare), .planted("    // \(Self.marker) x\n    let a = 1\n" + bare)],
                               rule: Self.bareStocks)
            #expect(Self.bareStocks(in: .planted("    // \(Self.marker) one\n    // sentence\n" + bare)).isEmpty)
        }
    }
}
