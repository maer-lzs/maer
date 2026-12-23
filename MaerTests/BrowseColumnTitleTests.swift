// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import SwiftUI
import Testing
@testable import Maer

/// In two columns an area's title stands once: an area that runs on into
/// the trailing column keeps its title's room there without the title.
struct BrowseColumnTitleTests {
    @Test("two columns: the title of an area that continues into the second column appears only on the left")
    func aContinuedAreaTitlesOnce() {
        let books: [BrowseSection] = [.librivox, .gutenberg, .archiveBooks, .oldTimeRadio, .publicFeeds, .independentFeeds]
        let halves = BrowseSection.columns(books)
        #expect(!halves.leading.isEmpty && !halves.trailing.isEmpty, "the precondition: the area spans both columns")
        #expect(BrowseSection.continuedGroups(leading: halves.leading, trailing: halves.trailing) == [.books])
        // Areas that end in the leading column title the trailing one themselves.
        let split = BrowseSection.continuedGroups(leading: [.recommendations, .charts], trailing: [.classical, .librivox])
        #expect(split.isEmpty)
    }

    /// The sources are clear blocks, so above a row only its title can
    /// leave a mark. That what the eye does not see is not read aloud
    /// either holds `BrowseFenceTests/whatIsHiddenIsNotRead`.
    @Test("the second column keeps the room of a continued area's title without the title, the next area has its own")
    @MainActor func theTrailingColumnHidesTheContinuedTitle() async throws {
        let sections: [BrowseSection] = [.librivox, .gutenberg, .archiveBooks, .classical]
        #expect(BrowseSection.columns(sections).trailing == [.archiveBooks, .classical], "the precondition: books run on")
        let shown = ViewWindow(BrowseColumns(sections: sections) { _ in Color.clear.frame(width: 120, height: 100) }
            .environment(\.verticalSizeClass, .regular), size: CGSize(width: 1000, height: 700))
        defer { shown.close() }
        guard await eventually("both columns stand", { shown.scrolls.map(\.rows.count) == [1, 2] }) else { return }
        let (leading, trailing) = (shown.scrolls[0], shown.scrolls[1])
        #expect(abs(leading.rows[0].minY - trailing.rows[0].minY) < 0.5, "the rows of one area do not stand level")
        /// The strip over a row where its title stands.
        func title(over row: CGRect, in column: ViewWindow.Scroll) throws -> Bool {
            try shown.isDrawn(in: CGRect(x: column.frame.minX, y: row.minY - 32, width: column.frame.width, height: 30))
        }
        let first = try title(over: leading.rows[0], in: leading)
        let continued = try title(over: trailing.rows[0], in: trailing)
        let next = try title(over: trailing.rows[1], in: trailing)
        #expect(first, "the area has no title at all")
        #expect(!continued, "the title of the area stands twice side by side")
        #expect(next, "an area that begins in the second column has no title")
    }
}
#endif
