// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The letter sections of the browse deck were built by copying the section
/// with each entry, quadratic in the size of a letter. They are appended to
/// in place now, with the same sections.
struct SearchDeckLinearTests {
    @Test("the sections grow in place, never by a copy per entry", .needsTheSources)
    func theSectionsGrowInPlace() throws {
        let deck = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/SearchDeck.swift"))
        #expect(!deck.contains("entries: sections[last].entries + [entry]"), "a copy of the section per entry")
        #expect(deck.contains("sections[last].entries.append(entry)"))
    }
}
#endif
