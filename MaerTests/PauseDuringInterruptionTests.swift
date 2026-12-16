// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A call or an alarm interrupts playback, and the end of the interruption
/// resumes it. A pause the person made during the interruption did not
/// clear that wish, so its end started playback again.
@MainActor
@Suite(.serialized)
struct PauseDuringInterruptionTests {
    @Test("a pause during an interruption holds after it ends")
    func aPauseDuringTheInterruptionHolds() async throws {
        let id = "pause-interruption-\(UUID().uuidString)"
        let server = HaltStandTests.Server(file: "/dev/null", position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        defer { model.stop(); ListeningStore.clearBackup(id) }
        model.isPlaying = true
        model.handleInterruption(began: true, shouldResume: false)
        #expect(model.resumeAfterInterruption, "the precondition: the interruption wants to resume")
        model.pause()
        #expect(!model.resumeAfterInterruption, "the pause left the wish to resume standing")
    }
}
#endif
