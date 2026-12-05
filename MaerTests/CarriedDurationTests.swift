// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A playlist carries a title's duration only when it is one: the encoder
/// of the rows throws at NaN and infinity before the transaction, and no
/// changed playlist of that write was saved, the next write held the same
/// row again.
struct CarriedDurationTests {
    @Test("a duration that is no number of seconds is not carried, a real one is")
    func onlyARealDurationIsCarried() {
        #expect(CarriedItem(id: "x", title: "T", duration: .nan).duration == nil)
        #expect(CarriedItem(id: "x", title: "T", duration: .infinity).duration == nil)
        #expect(CarriedItem(id: "x", title: "T", duration: -.infinity).duration == nil)
        #expect(CarriedItem(id: "x", title: "T", duration: -3).duration == nil)
        #expect(CarriedItem(id: "x", title: "T", duration: 0).duration == 0)
        #expect(CarriedItem(id: "x", title: "T", duration: 1234.5).duration == 1234.5)
    }

    @Test("a snapshot of a title with a broken duration encodes, so the playlist's write goes through")
    func aBrokenDurationDoesNotStopTheWrite() throws {
        let media = LibraryItemMedia(
            metadata: LibraryItemMetadata(title: "Book", authorName: "A", narratorName: nil, seriesName: nil,
                                          genres: nil, publishedYear: nil, description: nil),
            duration: .nan, chapters: nil, tracks: nil)
        let known = LibraryItem(id: "lva:book", media: media, addedAt: nil)
        let item = try #require(SyncCarried.snapshot(forId: "lva:book", known: known, coverURL: nil))
        #expect(item.duration == nil)
        #expect(throws: Never.self) { try JSONEncoder().encode(item) }
    }
}
#endif
