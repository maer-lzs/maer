// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A window cut from a fixed number rotates a small stock over pages it
    /// does not have. The page of the day (`CatalogRotation.dayPage`) takes
    /// the number the query last named.
    @Suite struct CatalogRotationFenceTests {
        /// Stocks held on the device count themselves.
        static let counted: Set<String> = ["ordered.count"]

        @Test("no window is cut from a fixed number, but by the page of the day")
        func noWindowIsCutFromAFixedNumber() throws {
            let offenders = ["CatalogRotation.page(total: 21_711, rowSize: 12, on: today)",
                             "CatalogRotation.page(\n    total: area.measuredTotal,\n    rowSize: 12, on: today)"]
                .map { TreeFile(path: "Sources/X.swift", text: $0) }
            Fence.eachFile(try Tree.shared.sources(), offenders: offenders) { file in
                file.squeezed.matches(of: #/CatalogRotation\.page\( ?total: ([^,]+),/#)
                    .map { $0.output.1.trimmingCharacters(in: .whitespaces) }
                    .filter { !Self.counted.contains($0) }
                    .map { "a window cut from \($0)" }
            }
        }
    }
}
