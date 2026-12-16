// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A pause owes the server its stand: it records it on the device and
/// marks it pending. The system stop and the halts after a failed load set
/// playing to false without either, so a following stop or background met
/// the gate without an own stand and the server kept the last tick.
@MainActor
@Suite(.serialized)
struct HaltWhilePlayingTests {
    private func model(_ id: String) async throws -> PlayerViewModel {
        let server = HaltStandTests.Server(file: "/dev/null", position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        return model
    }

    @Test("a halt while playing records the stand on the device and owes it to the server")
    func aHaltWhilePlayingOwesItsStand() async throws {
        let id = "halt-playing-\(UUID().uuidString)"
        let model = try await model(id)
        defer { model.stop(); ListeningStore.clearBackup(id) }
        model.isPlaying = true
        model.currentTime = 23
        model.pauseRecordPending = false
        model.haltedWhilePlaying()
        #expect(model.pauseRecordPending, "the halt owes no stand")
        #expect(ListeningStore.backup(id)?.first == 23, "the halt recorded no stand on the device")
    }

    @Test("a halt while nothing played owes nothing")
    func aHaltWhileSilentOwesNothing() async throws {
        let id = "halt-silent-\(UUID().uuidString)"
        let model = try await model(id)
        defer { model.stop(); ListeningStore.clearBackup(id) }
        model.isPlaying = false
        model.pauseRecordPending = false
        model.haltedWhilePlaying()
        #expect(!model.pauseRecordPending)
    }

    @Test("each of the five halts calls it before it stops playing", .needsTheSources)
    func everyHaltCallsIt() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerViewModel.swift"))
        for head in ["func handleMediaServicesReset()", "private func stopWaitingForPlan(", "private func handleItemLoadFailure(",
                     "private func stopAtHeld(index:", "private func stopAfterFailedRebuild()"] {
            let parts = text.components(separatedBy: head)
            #expect(parts.count == 2, "\(head) not found once")
            let body = parts.count == 2 ? (parts[1].components(separatedBy: "\n    }\n").first ?? "") : ""
            let call = body.range(of: "haltedWhilePlaying()")
            let stop = body.range(of: "isPlaying = false")
            #expect(call != nil, "\(head) does not call haltedWhilePlaying")
            if let call, let stop { #expect(call.lowerBound < stop.lowerBound, "\(head) calls it after it stopped playing") }
        }
    }

    /// The stop by the system itself, on one model: the notification
    /// reaches every live model, so the witness calls its handler.
    @Test("a stop by the system while playing owes the stand and stops playing")
    func theSystemStopOwesTheStand() async throws {
        let id = "halt-system-\(UUID().uuidString)"
        let model = try await model(id)
        defer { model.stop(); ListeningStore.clearBackup(id) }
        model.isPlaying = true
        model.currentTime = 31
        model.pauseRecordPending = false
        model.handleMediaServicesReset()
        #expect(!model.isPlaying)
        #expect(model.pauseRecordPending, "the system stop owes no stand")
        #expect(ListeningStore.backup(id)?.first == 31, "the system stop recorded no stand on the device")
    }

    @Test("the notification of the system stop runs the one handler", .needsTheSources)
    func theNotificationRunsTheHandler() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerViewModel.swift"))
        let observer = text.components(separatedBy: "private func observeMediaServicesReset() {").dropFirst().first?
            .components(separatedBy: "\n    }\n").first ?? ""
        #expect(observer.contains("AVAudioSession.mediaServicesWereResetNotification"))
        #expect(observer.contains("self?.handleMediaServicesReset()"))
    }
}
#endif
