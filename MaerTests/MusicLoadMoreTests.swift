// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A page of the music tab whose next page failed says so under what it
/// shows, with a way to try again, as the albums do; the failure is the
/// page's sentence only while the page is empty.
@MainActor
struct MusicLoadMoreTests {
    /// That the songs, a genre, the Jamendo shelf and the old records ask
    /// this one rule is held by the fence `everyDecisionIsAsked`.
    @Test("a failed next page is said under what the page shows, on an empty page the failure is the page's own")
    func aFailedNextPageIsSaid() {
        #expect(LoadFailedView.saysNextPage(failed: true, showsNothing: false), "a page says nothing when its next page fails")
        #expect(!LoadFailedView.saysNextPage(failed: true, showsNothing: true), "an empty page says its failure twice")
        #expect(!LoadFailedView.saysNextPage(failed: false, showsNothing: false))
        #expect(!LoadFailedView.saysNextPage(failed: false, showsNothing: true))
    }

    /// The old records ask only for the shelves still missing: a shelf that
    /// failed or that a cancel cut off comes at the next visit.
    @Test("the old records ask for the missing shelves, the popular row among them, and for no loaded one again")
    func theOldRecordsLoadWhatIsMissing() throws {
        let all = ShellacShelvesPage.missing(in: [:]).map(\.key)
        #expect(all == [ArchiveMusicCatalog.shellacAll.key] + ArchiveMusicCatalog.shellacShelves.map(\.key))
        try #require(all.count > 2, "the precondition: several shelves")
        // One loaded, one answered with nothing: both are answers.
        let answered = [all[1]: [LibraryItem(id: "lva:a", media: nil, addedAt: nil)], all[2]: []]
        #expect(ShellacShelvesPage.missing(in: answered).map(\.key) == all.filter { answered[$0] == nil },
                "one loaded shelf keeps the rest from loading, or is asked again")
        let complete = Dictionary(all.map { ($0, [LibraryItem]()) }, uniquingKeysWith: { first, _ in first })
        #expect(ShellacShelvesPage.missing(in: complete).isEmpty)
    }
}
#endif
