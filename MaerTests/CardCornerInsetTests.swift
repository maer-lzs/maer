// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The marks at the top right of a large card stand as far from its edges
/// as the pill and the ring at the bottom: one inset for every corner of
/// both cards.
@MainActor
struct CardCornerInsetTests {
    static func source(_ path: String) throws -> String {
        try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8)
    }

    static func count(_ text: String, _ part: String) -> Int {
        text.components(separatedBy: part).count - 1
    }

    @Test("the corners of a large card share one inset, the marks' own padding included")
    func theCardCornersShareOneInset() {
        #expect(CardMetrics.cornerInset == 12)
        #expect(CardMarks.edgePadding + CoverMarkSize.inset(.tile) == CardMetrics.cornerInset)
    }
}
#endif
