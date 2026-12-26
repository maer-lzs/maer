// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// While a rebuild of the library runs, a newer one waits parked. A
/// listening event rebuilt from the items of the running one and replaced
/// the parked newer list with the older one. Now it keeps the parked items
/// and only merges its progress, the newer entry winning.
@MainActor
struct ParkedRebuildTests {
    private func progress(_ fraction: Double, at ms: Double) -> BookProgress {
        BookProgress(fraction: fraction, isFinished: false, lastUpdate: ms, currentTime: fraction * 100)
    }

    @Test("progress merges entry by entry, the newer one winning")
    func theNewerEntryWins() {
        let parked = ["a": progress(0.1, at: 10), "b": progress(0.5, at: 50)]
        let local = ["a": progress(0.3, at: 30), "b": progress(0.2, at: 20), "c": progress(0.9, at: 90)]
        let merged = LibraryViewModel.progressMerged(parked, newer: local)
        #expect(merged["a"]?.lastUpdate == 30)
        #expect(merged["b"]?.lastUpdate == 50)
        #expect(merged["c"]?.lastUpdate == 90)
    }

    private func book(_ id: String) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil), addedAt: nil)
    }

    @Test("a listening event during a rebuild keeps the newer list that waits behind it")
    func theParkedItemsStay() async {
        let provider = MockProvider()
        provider.items = [book("old")]
        let model = LibraryViewModel(provider: provider, database: OwnDatabase.make())
        await model.loadLibrary()
        #expect(model.entries.map(\.id) == ["old"], "the precondition: the library stands with one book")
        // While a rebuild from the old list runs, a load brings a second
        // book and waits behind it; then a listening event arrives.
        model._testDuringRebuild = { [weak model] in
            model?._testDuringRebuild = nil
            provider.items = [self.book("old"), self.book("new")]
            await model?.loadLibrary()
            await model?.refreshContinueRows()
        }
        await model.refreshContinueRows()
        #expect(model._testDuringRebuild == nil, "the precondition: the load met a running rebuild")
        await eventually("the newer list is shown") { model.entries.count == 2 }
        #expect(model.entries.map(\.id).sorted() == ["new", "old"], "the listening event put the older list back")
    }
}

/// The lists a rebuild hands over were built for the sort and the filter at
/// its start. One chosen while it ran gets its own lists.
@MainActor
@Suite(.ownStores)
struct ChoiceDuringRebuildTests {
    private func book(_ id: String, addedAt: Double) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(
            metadata: LibraryItemMetadata(title: id, authorName: nil, narratorName: nil, seriesName: nil,
                                          genres: nil, publishedYear: nil, description: nil),
            duration: 100, chapters: nil, tracks: nil), addedAt: addedAt)
    }

    @Test("a sort chosen while a rebuild runs orders the list after it", arguments: [true, false])
    func theChosenSortHolds(whileItRuns: Bool) async {
        let provider = MockProvider()
        provider.items = [book("alpha", addedAt: 1), book("beta", addedAt: 2)]
        let model = LibraryViewModel(provider: provider, database: OwnDatabase.make())
        model.notesChoice = { _, _ in }
        model.sortOption = .titel
        await model.loadLibrary()
        #expect(model.sortedFilteredEntries.map(\.id) == ["alpha", "beta"], "the precondition: by title")
        if whileItRuns {
            model._testDuringRebuild = { [weak model] in
                model?._testDuringRebuild = nil
                model?.sortOption = .zuletztHinzugefuegt
            }
        } else {
            model.sortOption = .zuletztHinzugefuegt
        }
        let built = model.entriesStamp
        await model.refreshContinueRows()
        await eventually("the rebuild is taken over") { model.entriesStamp > built }
        #expect(model.sortedFilteredEntries.map(\.id) == ["beta", "alpha"], "the list stands in the sort of before")
        #expect(model.seriesGroupedEntries.count == 2)
    }
}
#endif
