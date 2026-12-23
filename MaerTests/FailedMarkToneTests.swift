// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import SwiftUI
import Testing
@testable import Maer

/// The two marks that say something went wrong share one colour, from one
/// place: a download that failed and a feed that refused access.
@MainActor
struct FailedMarkToneTests {
    /// The colour that fills most of a drawn mark.
    private func fill(_ mark: some View) throws -> DrawnSurface.Pixels.Colour {
        let drawn = try DrawnSurface.pixels(mark, scale: 2)
        let solid = drawn.all.filter { $0.alpha == 255 && $0.spread > 60 }
        let counted = Dictionary(grouping: solid) { [$0.red, $0.green, $0.blue] }
        return try #require(counted.values.max { $0.count < $1.count }?.first, "the mark has no colour")
    }

    @Test("the failed download and the refused feed both wear the alert tone")
    func oneAlertTone() throws {
        let alert = try fill(GlyphTone.alert.frame(width: 22, height: 22))
        for mark in [StandardCoverMarks(availability: .failed, coverSide: 500), StandardCoverMarks(lock: .refused, coverSide: 500)] {
            #expect(try fill(mark) == alert)
        }
    }
}
#endif
