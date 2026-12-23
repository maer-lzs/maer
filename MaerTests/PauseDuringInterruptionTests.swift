// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Combine
import Foundation
@testable import Maer

/// A call or an alarm interrupts playback, and the end of the interruption
/// resumes it. A pause the person made during the interruption did not
/// clear that wish, so its end started playback again.
@MainActor
struct PauseDuringInterruptionTests {
    @Test("a pause during an interruption holds after it ends", .heldTrack, .ownStores)
    func aPauseDuringTheInterruptionHolds() async throws {
        let id = "pause-interruption-\(UUID().uuidString)"
        let server = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        defer { model.stop() }
        model.isPlaying = true
        model.handleInterruption(began: true, shouldResume: false)
        #expect(model.resumeAfterInterruption, "the precondition: the interruption wants to resume")
        model.pause()
        #expect(!model.resumeAfterInterruption, "the pause left the wish to resume standing")
    }

    @Test("headphones that go away during an interruption end the wish to resume, and a start on its way", .heldTrack, .ownStores)
    func aLostOutputDuringTheInterruptionHolds() async throws {
        let id = "lost-output-\(UUID().uuidString)"
        let server = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        defer { model.stop() }
        model.isPlaying = true
        model.handleInterruption(began: true, shouldResume: false)
        try #require(model.resumeAfterInterruption, "the precondition: the interruption wants to resume")
        let waiting = model.waitWindow
        model.outputLost()
        #expect(!model.resumeAfterInterruption, "the end of the call would play over the speaker")
        #expect(!WaitWindow.stillStands(waiting, model.waitWindow), "a start on its way would play over the speaker")
    }

    @Test("a start the system refuses the sound says so and does not count as playing", .heldTrack, .ownStores)
    func aRefusedSessionStartsNothing() async throws {
        struct Refused: Error {}
        let id = "refused-session-\(UUID().uuidString)"
        let server = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        defer { model.stop() }
        var starts = 0
        let counted = model.playbackStarts.sink { starts += 1 }
        defer { counted.cancel() }
        model.takesTheSession = { throw Refused() }
        model.play()
        #expect(!model.isPlaying, "the button shows a pause while nothing plays")
        #expect(starts == 0, "a start that did not happen was counted")
        #expect(model.sourceHint?.kind == .cannotPlay)
        model.takesTheSession = {}
        model.play()
        #expect(model.isPlaying, "the next press does not start")
    }
}
#endif
