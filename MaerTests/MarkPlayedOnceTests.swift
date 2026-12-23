// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Marking the active title as played asks once what follows and hands that
/// answer on: asked twice, the two answers could differ.
@MainActor
struct MarkPlayedOnceTests {
    @Test("marking as played asks what follows once and leaves both lists")
    func oneAnswer() {
        let media = LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil)
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        coordinator._seedActivePlayerForUITest(item: LibraryItem(id: "A", media: media, addedAt: nil),
                                               detail: LibraryItemDetail(id: "A", media: media, userMediaProgress: nil),
                                               chapters: [], currentChapterIndex: 0, isFallback: false)
        coordinator.orders.playLast("A")
        coordinator.markPlayedAndAdvance(itemId: "A")
        #expect(coordinator._testAdvanceQuestions == 1)
        #expect(!coordinator.orders.ids.contains("A"), "the heard title stayed in Up Next")
    }
}
#endif
