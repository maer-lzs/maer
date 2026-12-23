// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A large jump from the lock screen asks first. Cancelling it jumps back,
/// and that jump back, as long as the one before, asked a second time.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct CancelledJumpTests {
    @Test("the jump back after a cancelled lock screen jump does not ask again", .heldTrack)
    func theJumpBackAsksNothing() async throws {
        let id = "cancelled-jump-\(UUID().uuidString)"
        let server = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        defer { model.stop() }
        model.suppressConflictForNextSync = false
        model.suspiciousLockscreenJump = .init(beforeTime: 100, afterTime: 400)
        model.cancelLockscreenJump()
        #expect(model.suspiciousLockscreenJump == nil)
        #expect(model.suppressConflictForNextSync, "the jump back would ask again")
    }
}
#endif
