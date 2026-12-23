// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing) && DEBUG
import Testing
import Foundation
@testable import Maer

/// A gesture whose open fails takes back all it changed: the standby
/// pointer and the title heard last. A start that stands chooses anew and
/// forgets what was heard last.
@MainActor
@Suite(.ownStores)
struct HeardLastWithdrawTests {
    private func item(_ id: String) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(
            metadata: LibraryItemMetadata(title: id, authorName: nil, narratorName: nil,
                                          seriesName: nil, genres: nil, publishedYear: nil, description: nil),
            duration: 100, chapters: nil, tracks: nil), addedAt: nil)
    }

    /// The player of a device that stood so before the gesture.
    private func stand(pointer: String?, heard: String?) -> PlayerCoordinator {
        AppStorageKeys.lastPlayedItemIdValue = pointer
        AppStorageKeys.heardLastItemIdValue = heard
        return CoordinatorRig.make(provider: MockProvider())
    }

    @Test("a title heard to its end, then an open that fails: the title is heard last again and the bar names it")
    func aFailedOpenKeepsHeardLast() async {
        let coord = stand(pointer: nil, heard: "mso:ended")
        // MockProvider throws on the detail fetch: the real failure path.
        await coord.open(item: item("abspod:never-opens"), autoplay: false)
        #expect(AppStorageKeys.heardLastItemIdValue == "mso:ended")
        #expect(AppStorageKeys.lastPlayedItemIdValue == nil)
        #expect(MiniBarFill.of(hasSession: false, waiting: [], lastPlayed: AppStorageKeys.lastPlayedItemIdValue,
                               heardLast: AppStorageKeys.heardLastItemIdValue) == .lastPlayed("mso:ended"))
    }

    @Test("an overtaking gesture that fails gives back the title heard before the first")
    func anOvertakingGestureKeepsHeardLast() {
        let coord = stand(pointer: nil, heard: "mso:ended")
        coord.beginOwnSession(item("abspod:B-tapped"), origin: .gesture)
        coord.beginOwnSession(item("abspod:C-overtakes"), origin: .gesture)
        coord.withdrawOwnSession()
        #expect(AppStorageKeys.heardLastItemIdValue == "mso:ended")
        #expect(AppStorageKeys.lastPlayedItemIdValue == nil)
    }

    @Test("a start that stands forgets the title heard last; nothing is left to take back")
    func aStartThatStandsChoosesAnew() {
        let coord = stand(pointer: nil, heard: "mso:ended")
        coord.beginOwnSession(item("abspod:B-opens"), origin: .gesture)
        coord.confirmOwnSession()
        coord.withdrawOwnSession()
        #expect(AppStorageKeys.heardLastItemIdValue == nil)
        #expect(AppStorageKeys.lastPlayedItemIdValue == "abspod:B-opens")
    }

    /// What stood before a gesture: the waiting title and the one heard last.
    nonisolated struct Before: Sendable {
        let pointer: String?
        let heard: String?
    }

    @Test("a failed open gives back the waiting title and the title heard last together, whichever of them stood",
          arguments: [Before(pointer: "abspod:waits", heard: nil), Before(pointer: nil, heard: "mso:ended"),
                      Before(pointer: "abspod:waits", heard: "mso:ended"), Before(pointer: nil, heard: nil)])
    func aFailedOpenGivesBackBoth(_ before: Before) {
        let coord = stand(pointer: before.pointer, heard: before.heard)
        coord.beginOwnSession(item("abspod:B-tapped"), origin: .gesture)
        #expect(AppStorageKeys.lastPlayedItemIdValue == "abspod:B-tapped", "the precondition: the gesture took the pointer")
        coord.withdrawOwnSession()
        #expect(AppStorageKeys.lastPlayedItemIdValue == before.pointer)
        #expect(AppStorageKeys.heardLastItemIdValue == before.heard)
    }
}
#endif
