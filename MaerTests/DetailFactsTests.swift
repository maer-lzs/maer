// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import SwiftUI
import Testing
@testable import Maer

/// The lines above the main button of a detail page stand from the first
/// drawing on, so the button does not move when the detail comes.
@MainActor
struct DetailFactsTests {
    private static func media(narrator: String? = nil, series: String? = nil, genre: String? = nil, year: String? = nil,
                              duration: Double? = nil) -> LibraryItemMedia {
        LibraryItemMedia(metadata: LibraryItemMetadata(title: "T", authorName: "A", narratorName: narrator, seriesName: series,
                                                       genres: genre.map { [$0] }, publishedYear: year.map(LenientString.init),
                                                       description: nil),
                         duration: duration, chapters: nil, tracks: nil)
    }

    @Test("the book page says series, narrator, genre, year and length of its entry before its detail came")
    func theBookPageOpensWithItsFacts() {
        let provider = MockProvider()
        let item = Maer.LibraryItem(id: "b1", media: Self.media(narrator: "N", series: "S #1", genre: "G", year: "1999", duration: 7_200),
                               addedAt: nil)
        let page = BookDetailScreen(entry: LibraryEntry(item: item, progress: nil), coordinator: CoordinatorRig.make(provider: provider),
                                    libraryViewModel: LibraryViewModel(provider: provider, database: OwnDatabase.make()))
        let lines = ViewParts.words(in: page.infoSection(withPadding: true))
        for value in ["S #1", "N", "G", "1999", DurationText.length(seconds: 7_200)] {
            #expect(lines.contains(value), "\(value) comes only with the detail")
        }
    }

    @Test("the album page says year and genre of its entry before its detail came")
    func theAlbumPageOpensWithItsFacts() {
        let item = Maer.LibraryItem(id: "sub:album:facts", media: Self.media(genre: "Rock", year: "1999"), addedAt: nil)
        let page = MusicAlbumView(item: item, playerCoordinator: CoordinatorRig.make(provider: MockProvider()))
        #expect(page.metaLine.hasPrefix("1999 · Rock"), "\(page.metaLine)")
    }

    @Test("an entry that knows nothing leaves the lines out, and once the detail came it alone counts")
    func theDetailWins() {
        let bare = Maer.LibraryItem(id: "b1", media: nil, addedAt: nil)
        #expect(DetailFacts.media(entry: bare, detail: nil) == nil)
        let entry = Maer.LibraryItem(id: "b1", media: Self.media(narrator: "old", genre: "old"), addedAt: nil)
        let detail = LibraryItemDetail(id: "b1", media: Self.media(narrator: "new"), userMediaProgress: nil)
        #expect(DetailFacts.media(entry: entry, detail: detail) == detail.media, "a fact the detail does not name stands")
    }
}
#endif
