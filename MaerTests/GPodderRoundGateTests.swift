// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A gpodder occasion during a running round is kept and runs once after
/// it, never dropped and never lost at the round's end.
struct GPodderRoundGateTests {
    @Test("an occasion during a round is noted, and the end runs once again; a quiet round runs no second")
    func noteAndRunAgain() {
        var gate = GPodderRoundGate()
        let first = gate.begin(), beside = gate.begin(), again = gate.begin(), runsAgain = gate.end()
        let next = gate.begin(), quietEnd = gate.end(), open = gate.begin()
        #expect(first)
        #expect(!beside, "a second round started beside the first")
        #expect(!again)
        #expect(runsAgain, "the occasion during the round was lost")
        #expect(next)
        #expect(!quietEnd, "a quiet round asked for another")
        #expect(open, "the gate stayed shut after a round")
    }

    /// Two occasions at once over a real round: the second round begins only
    /// after the first has asked for everything, and it does begin.
    @Test("two occasions at once run two rounds, one after the other", .ownStores)
    @MainActor
    func roundUsesTheGate() async throws {
        let server = try await OwnPodcastStore.gpodder()
        defer { server.stop() }
        OwnPodcastStore.signIn(to: server)
        try #require(GPodderSync.followsTheSubscriptions(on: MaerDatabase.restingShelf, quietly: true),
                     "gpodder rests in this host, so no round runs")
        try await OwnPodcastStore.run { _ in
            let sync = GPodderSync()
            async let first = sync.reconcile()
            async let beside = sync.reconcile()
            _ = await (first, beside)
            await eventually("the second round is through") { server.requests.count >= 7 }
            let asked = server.requests.map { request in
                ["auth", "devices", "subscriptions", "episodes"].first { request.path.contains("/\($0)/") } ?? request.path
            }
            // The device is registered once.
            #expect(asked == ["auth", "devices", "subscriptions", "episodes", "auth", "subscriptions", "episodes"])
        }
    }
}
#endif
