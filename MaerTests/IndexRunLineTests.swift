// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The index runs of the music tiles are countable in a device log: one
/// line per network question, the answer unchanged.
struct IndexRunLineTests {
    struct Refused: Error {}

    @Test("the line has the form of the metadata line")
    func theLineHasTheCatalogueShape() {
        #expect(IndexRunLine.line(kind: "mosaic", ms: 12, reason: "ok") == "INDEXRUN kind=mosaic ms=12 reason=ok")
    }

    @Test("measured answers like try?: the value, or nil on every error")
    func measuredAnswersLikeTry() async {
        #expect(await IndexRunLine.measured("mosaic", id: "x") { 3 } == 3)
        #expect(await IndexRunLine.measured("mosaic", id: "x") { () throws -> Int in throw Refused() } == nil)
    }
}
#endif
