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
    @Test("a letter with many titles keeps every one of them once, in the order of the sort")
    func theSectionsGrowInPlace() {
        let entries = (0..<600).reversed().map { number in
            let title = "A" + String(1000 + number)
            return LibraryEntry(item: LibraryItem(id: title, media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: title, authorName: nil, narratorName: nil, seriesName: nil, genres: nil,
                                              publishedYear: nil, description: nil), duration: 1, chapters: nil, tracks: nil), addedAt: nil),
                                progress: nil)
        }
        let deck = SearchDeck.build(entries: entries, shows: [], albums: [])
        #expect(deck.letterSections.map(\.letter) == ["A"])
        #expect(deck.letterSections.first?.entries.map(\.id) == (0..<600).map { "A" + String(1000 + $0) })
    }
}
#endif
