// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The library sorted by series twice, with the same comparison written
/// out in two places, and descending reversed the whole list: the volumes
/// of a series came last to first, and the books without a series moved
/// to the top. Descending turns the series around, nothing else.
struct SeriesOrderTests {
    private func before(_ a: (String?, String), _ b: (String?, String), ascending: Bool) -> Bool {
        LibraryViewModel.seriesOrder(a.0, a.1, b.0, b.1, ascending: ascending)
    }

    @Test("ascending: series by name and volume, books without a series at the end by title")
    func ascending() {
        #expect(before(("Alpha #2", "x"), ("Alpha #10", "y"), ascending: true))
        #expect(before(("Alpha #1", "x"), ("Beta #1", "y"), ascending: true))
        #expect(before(("Beta #1", "x"), (nil, "a"), ascending: true))
        #expect(before((nil, "a"), (nil, "b"), ascending: true))
    }

    @Test("descending turns the series around and keeps the volumes and the books without a series")
    func descending() {
        #expect(before(("Beta #1", "x"), ("Alpha #1", "y"), ascending: false), "the series are not turned around")
        #expect(before(("Alpha #1", "x"), ("Alpha #2", "y"), ascending: false), "the volumes came last to first")
        #expect(before(("Alpha #1", "x"), (nil, "a"), ascending: false), "the books without a series moved to the top")
        #expect(before((nil, "a"), (nil, "b"), ascending: false))
    }

    @Test("the list and the stacks take the one order in both directions, and nothing turns them around afterwards",
          arguments: [true, false])
    func onePlace(ascending: Bool) {
        let books: [(id: String, series: String?)] = [
            ("beta 1", "Beta #1"), ("alone b", nil), ("alpha 10", "Alpha #10"), ("beta 2", "Beta #2"),
            ("alpha 2", "Alpha #2"), ("alone a", nil),
        ]
        let entries = books.map { book in
            LibraryEntry(item: LibraryItem(id: book.id, media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: book.id, authorName: nil, narratorName: nil, seriesName: book.series,
                                              genres: nil, publishedYear: nil, description: nil),
                duration: 100, chapters: nil, tracks: nil), addedAt: nil), progress: nil)
        }
        let alpha = ["alpha 2", "alpha 10"], beta = ["beta 1", "beta 2"]
        let expected = (ascending ? alpha + beta : beta + alpha) + ["alone a", "alone b"]
        let list = LibraryViewModel.sortedFiltered(entries: entries, sort: .serie, ascending: ascending,
                                                   filter: .alle, downloadedIds: [])
        #expect(list.map(\.id) == expected, "the list")
        let stacks = LibraryViewModel.seriesGrouped(entries: entries, ascending: ascending, filter: .alle, downloadedIds: [])
        let shown = stacks.flatMap { stack -> [String] in
            switch stack {
            case .single(let entry): [entry.id]
            case .series(_, let entries): entries.map(\.id)
            }
        }
        #expect(shown == expected, "the stacks")
        #expect(stacks.count == 4, "two stacks and two single books")
    }
}
#endif
