// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Testing
@testable import Maer

/// A pause owes the server its stand: it records it on the device and
/// marks it pending. The system stop and the halts after a failed load set
/// playing to false without either, so a following stop or background met
/// the gate without an own stand and the server kept the last tick.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct HaltWhilePlayingTests {
    private func model(_ id: String) async throws -> PlayerViewModel {
        let server = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        return model
    }

    @Test("a halt while playing records the stand on the device and owes it to the server", .heldTrack)
    func aHaltWhilePlayingOwesItsStand() async throws {
        let id = "halt-playing-\(UUID().uuidString)"
        let model = try await model(id)
        defer { model.stop() }
        model.isPlaying = true
        model.currentTime = 23
        model.pauseRecordPending = false
        model.haltedWhilePlaying()
        #expect(model.pauseRecordPending, "the halt owes no stand")
        #expect(ListeningStore.backup(id)?.first == 23, "the halt recorded no stand on the device")
    }

    @Test("a halt while nothing played owes nothing", .heldTrack)
    func aHaltWhileSilentOwesNothing() async throws {
        let id = "halt-silent-\(UUID().uuidString)"
        let model = try await model(id)
        defer { model.stop() }
        model.isPlaying = false
        model.pauseRecordPending = false
        model.haltedWhilePlaying()
        #expect(!model.pauseRecordPending)
    }

    /// A title that fails after some seconds halts by itself and owes its
    /// stand, else the gate of the writes holds the halt's round
    /// (`noOwnStand`). Unheard it owes none (`HaltUnheardTests`).
    @Test("a title that fails after some seconds were heard halts and still hands its stand to the server")
    func aFailedLoadOwesItsStand() async throws {
        let server = HaltStandTests.Server(file: DeadTrack.file, position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: "halt-load-\(UUID().uuidString)"))
        await model.reconcileWithServer()
        model.takesTheSession = {}
        // The file may have failed in the load already; the hint has to
        // come from this start.
        model.sourceHint = nil
        model.play()
        // Heard up to here; the clock of a track that never loads says nothing.
        model.currentTime = 23
        await eventually("the load failed") { model.sourceHint?.kind == .loadFailed }
        try #require(!model.isPlaying, "the precondition: the failure halts")
        await eventually("the halt's own round brought its stand to the server") { server.position == 23 }
        #expect(server.position == 23, "the halt told the server another place: \(server.position)")
    }

    /// The notification comes over a centre of the case's own: the app's
    /// reaches every player of the process, also those of the suites that
    /// run beside this one.
    @Test("a stop by the system while playing owes the stand and stops playing", .heldTrack)
    func theSystemStopOwesTheStand() async throws {
        let id = "halt-system-\(UUID().uuidString)"
        let notices = NotificationCenter()
        let server = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make(),
                                    systemNotices: notices)
        defer { model.stop() }
        model.answerInOwnSettings()
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        model.isPlaying = true
        model.currentTime = 31
        model.pauseRecordPending = false
        // A round that wrote clears the stand on the device: held here, so
        // both are seen.
        server.holdsNextWrite = true
        defer { server.release() }
        notices.post(name: AVAudioSession.mediaServicesWereResetNotification, object: AVAudioSession.sharedInstance())
        await eventually("the system stop halts the player") { !model.isPlaying }
        await eventually("the halt's own round writes") { server.isHolding }
        #expect(ListeningStore.backup(id)?.first == 31, "the system stop recorded no stand on the device")
        #expect(model.pauseRecordPending, "the system stop owes no stand")
        server.release()
        await eventually("the stand of the system stop reached the server") { server.position == 31 }
    }
}
#endif
