// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Every skip read the time in its own task, and the time is set only after
/// the player's seek: two fast taps on +30 both counted from the same place
/// and moved 30 seconds, not 60.
@MainActor
@Suite(.serialized)
struct FastSkipsTests {
    @Test("two fast skips of 20 seconds aim 40 seconds ahead, within the title of 60")
    func twoFastSkipsAdd() async throws {
        let id = "fast-skips-\(UUID().uuidString)"
        let server = HaltStandTests.Server(file: "/dev/null", position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        defer { model.stop(); ListeningStore.clearBackup(id) }
        model.currentTime = 10
        model.skip(by: 20)
        model.skip(by: 20)
        #expect(model.pendingSkipTarget == 50, "the second skip counted from the old place: \(String(describing: model.pendingSkipTarget))")
    }
}
#endif
