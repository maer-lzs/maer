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
    /// The coordinator's `open` cannot run in a unit test (its provider
    /// comes from the session), so the wiring is read.
    @Test("the current open ends the loading at every way out, from right after its begin", .needsTheSources)
    func theCurrentOpenEndsTheLoadingEverywhere() throws {
        let coordinator = try FetchAnswerTests.squeezedSource("Sources/ViewModels/PlayerCoordinator.swift")
        let begin = "guard let generation = openGate.begin(itemId: item.id, restart: restart, autoplay: autoplay) else { return } defer { openGate.finish(generation) } defer { if openGate.isCurrent(generation) { isLoading = false } }"
        #expect(coordinator.contains(begin))
        #expect(coordinator.components(separatedBy: "if openGate.isCurrent(generation) { isLoading = false }").count - 1 == 1,
                "a second end of the loading stands later in the open")
    }
}
#endif
