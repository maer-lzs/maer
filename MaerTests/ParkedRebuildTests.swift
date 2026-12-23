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
#endif
