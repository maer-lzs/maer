// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A jump that belongs to an open hits only the title that was opened. An
/// open that is refused leaves the running title as the session's, and a
/// jump after it moved that title and wrote its position.
@MainActor
@Suite(.ownStores, .ownWidgetFiles)
struct OpenThenSeekTests {
    @Test("a seek after an opening happens only when the opening stands")
    func theJumpStandsOnlyWithItsOpen() {
        #expect(PlayerCoordinator.jumpStands(opened: "b", active: "b", loaded: "b"))
        #expect(!PlayerCoordinator.jumpStands(opened: "b", active: "a", loaded: "a"),
                "the open of b is refused, a still runs: the jump hits a")
        #expect(!PlayerCoordinator.jumpStands(opened: "b", active: "b", loaded: "a"),
                "the session names b, its player still holds a")
        #expect(!PlayerCoordinator.jumpStands(opened: "b", active: nil, loaded: nil))
    }

    @Test("a rejected opening without a session does not seek and leaves the session empty")
    func aRefusedOpenJumpsNowhere() async {
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        let title = LibraryItem(id: "open-seek-\(UUID().uuidString)", media: nil, addedAt: nil)
        // Offline and not downloaded: the open is refused before anything is
        // taken down.
        await Reachability.$assumed.withValue(false) {
            await coordinator.open(item: title, thenSeekTo: 120)
        }
        #expect(coordinator.viewModel == nil && coordinator.activeItem == nil, "a refused open left a session")
    }

    @Test("a refused opening leaves the title that stands by where it is, the jump does not reach it")
    func aRefusedOpenLeavesTheHeldTitle() async throws {
        let rig = try ChapterEntryWayTests.Rig(stand: 50)
        defer { rig.end() }
        await Reachability.$assumed.withValue(true) {
            await rig.coordinator.open(item: ChapterEntryWayTests.Rig.title(rig.bookId), autoplay: false, origin: .mirror)
        }
        let held = try #require(rig.coordinator.viewModel, "the precondition: a title stands by")
        try #require(held.currentTime == 50, "the precondition: it stands at 50")
        await Reachability.$assumed.withValue(false) {
            await rig.coordinator.open(item: ChapterEntryWayTests.Rig.title("open-seek-\(UUID().uuidString)"), thenSeekTo: 120)
        }
        for _ in 0..<20 { await Task.yield() }
        #expect(rig.coordinator.viewModel?.currentTime == 50, "the jump of the refused open moved the title that stood by")
    }
}
#endif
