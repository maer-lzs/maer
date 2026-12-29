// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The page of an author or a series: order, count and columns.
struct BookShelfTests {
    private func entry(_ id: String, _ fraction: Double? = nil, finished: Bool = false, at: Double = 0) -> LibraryEntry {
        LibraryEntry(item: LibraryItem(id: id, media: nil, addedAt: nil),
                     progress: fraction.map { BookProgress(fraction: $0, isFinished: finished, lastUpdate: at, currentTime: nil) })
    }

    @Test("the books being heard stand first, the last heard in front; the rest keeps its order, also a finished one")
    func theRunningBookIsFirst() {
        let books = [entry("new"), entry("done", 1, finished: true, at: 900), entry("older", 0.2, at: 100), entry("last", 0.6, at: 500), entry("other")]
        #expect(BookShelfRule.startedFirst(books).map(\.id) == ["last", "older", "new", "done", "other"])
    }

    @Test("the line counts what counts as finished: the mark, and a place at the end without it")
    func theFinishedAreCounted() {
        #expect(BookShelfRule.finished([entry("a", 1, finished: true), entry("b", 1), entry("c", 0.5), entry("d")]) == 2)
        #expect(BookShelfRule.finished([]) == 0)
    }

    @Test("one book a row on a phone, several beside each other on a wide page, never wider than the page", arguments: [
        (CGFloat(375), 1), (402, 1), (440, 1), (744, 2), (1032, 3), (1376, 4),
    ])
    func theColumnsFollowTheWidth(width: CGFloat, columns: Int) {
        #expect(BookShelfRule.columns(width: width) == columns)
        let side = BookShelfRule.side(width: width)
        #expect(side >= BookShelfRule.minSide && side * CGFloat(columns) <= width, "a side of \(side)")
    }
}
#endif
