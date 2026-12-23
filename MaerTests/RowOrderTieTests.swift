// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Continue and Recently Added sort the values of a dictionary by a
/// moment, and two titles with the same moment came in a changing order
/// from one rebuild to the next.
struct RowOrderTieTests {
    @Test("newest first, and at the same moment always the same order")
    func theTable() {
        #expect(LibraryViewModel.newestFirst(9, "b", 5, "a"))
        #expect(!LibraryViewModel.newestFirst(5, "a", 9, "b"))
        #expect(LibraryViewModel.newestFirst(5, "a", 5, "b"))
        #expect(!LibraryViewModel.newestFirst(5, "b", 5, "a"))
    }

    @Test("titles with the same moment stand in one order in Continue and in Recently Added, on every rebuild")
    func bothRowsUseIt() {
        // Nine ids: a row left in the order of a dictionary would hold this
        // order by chance once in 362880 runs.
        let ids = (1...9).map { "tie-\($0)" }
        let items = ids.map { id in
            LibraryItem(id: id, media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: id, authorName: nil, narratorName: nil, seriesName: nil,
                                              genres: nil, publishedYear: nil, description: nil),
                duration: 100, chapters: nil, tracks: nil), addedAt: 7)
        }
        let progress = Dictionary(uniqueKeysWithValues: ids.map {
            ($0, BookProgress(fraction: 0.5, isFinished: false, lastUpdate: 5))
        })
        let built = LibraryViewModel.computeRebuild(LibraryViewModel.RebuildInput(
            items: items.reversed(), progress: progress, queued: [:], localCache: [], seedContinue: [], seedRecent: [],
            sort: .titel, ascending: true, filter: .alle, downloadedIds: []))
        #expect(built.continueListening.map(\.id) == ids, "Continue changes its order between rebuilds")
        #expect(built.recentlyAdded.map(\.id) == ids, "Recently Added changes its order between rebuilds")
    }
}
#endif
