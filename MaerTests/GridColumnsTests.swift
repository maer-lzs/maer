// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A cell of the full row page is as wide as its column: on a 393 pt phone
/// two columns of 172.5 pt instead of two 150 pt cells with room beside
/// them.
struct GridColumnsTests {
    @Test("a cell is as wide as its column, as many columns as fit")
    func aCellFillsItsColumn() {
        let phone = GridColumns.layout(available: 393 - 32, minimum: 150, spacing: 16)
        #expect(phone == .init(count: 2, width: 172), "two columns on a 393 pt phone, each filled: \(phone)")
        let filled = Double(phone.count) * phone.width + 16 * Double(phone.count - 1)
        #expect(filled <= 361 && filled > 361 - Double(phone.count), "the columns take the width, at most a point lost per column")
        let pad = GridColumns.layout(available: 1024 - 32, minimum: 150, spacing: 16)
        #expect(pad.count == 6 && pad.width >= 150, "a wide page takes as many columns as fit: \(pad)")
    }

    @Test("below one column and before the measurement, one column at the minimum width")
    func belowOneColumnOneColumn() {
        #expect(GridColumns.layout(available: 0, minimum: 150, spacing: 16) == .init(count: 1, width: 150))
        #expect(GridColumns.layout(available: 120, minimum: 150, spacing: 16) == .init(count: 1, width: 150))
        #expect(GridColumns.layout(available: 150, minimum: 150, spacing: 16) == .init(count: 1, width: 150))
        #expect(GridColumns.layout(available: 315, minimum: 150, spacing: 16) == .init(count: 1, width: 315),
                "one point short of two columns: one column, as wide as the page")
        #expect(GridColumns.layout(available: 316, minimum: 150, spacing: 16) == .init(count: 2, width: 150))
    }
}
#endif
