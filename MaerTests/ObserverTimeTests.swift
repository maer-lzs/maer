// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import Maer

/// The player's clock calls outside the main actor, with the time of that
/// moment. A jump made before the tick runs has set a newer place, and the
/// clock's older time would pull it back.
@MainActor
@Suite(.ownStores, .ownWidgetFiles)
struct ObserverTimeTests {
    @Test("the tick reads the player's time when it runs, not the time the clock was called with", .needsAudio)
    func theTimeIsReadAfterTheHop() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = CutOffServer(file: file.path, position: 0)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        model.answerInOwnSettings()
        await model.load(item: try await server.fetchItemDetail(itemId: "clock-\(UUID().uuidString)"))
        await eventually("the track is ready") { model.player?.currentItem?.status == .readyToPlay }
        await model.seek(to: 20, userInitiated: false)
        // Another place than either, so the tick has to write one.
        model.currentTime = 40
        await model.clockCalled(at: CMTime(seconds: 3, preferredTimescale: 1000)).value
        #expect(abs(model.currentTime - 20) < 1, "the tick set the place to \(model.currentTime)")
    }
}
#endif
