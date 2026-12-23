// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The loading of an open belongs to the current open, at every way out:
/// an open that a newer one overtook left its loading standing when the
/// newer one returned before its own load, as offline with a title that
/// is not on the device, and the player showed a load without a session.
struct OpenLoadingTests {
    @Test("a title refused offline, opened over one that still loads, leaves no loading behind, nor does the one it overtook",
          .ownStores, .ownWidgetFiles)
    @MainActor
    func theCurrentOpenEndsTheLoadingEverywhere() async throws {
        let provider = HeldDetailProvider()
        let coordinator = CoordinatorRig.make(provider: provider)
        coordinator.route = { _ in provider }
        func title(_ name: String) -> LibraryItem { LibraryItem(id: "\(name)-\(UUID().uuidString)", media: provider.media, addedAt: nil) }
        let overtaken = Task { @MainActor in
            await Reachability.$assumed.withValue(true) { await coordinator.open(item: title("overtaken"), autoplay: false) }
        }
        try #require(try await provider.asked(), "the precondition: the first open waits for its detail")
        #expect(coordinator.isLoading, "the precondition: the first open loads")
        await Reachability.$assumed.withValue(false) { await coordinator.open(item: title("refused"), autoplay: false) }
        #expect(!coordinator.isLoading, "the refused open left the loading of the one it overtook")
        provider.release()
        await overtaken.value
        #expect(!coordinator.isLoading, "the overtaken open left a loading of its own")
        #expect(coordinator.viewModel == nil)
    }
}
#endif
