// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import UIKit
@testable import Maer

/// Every rebuilt queue cleared the station's picture, also for the same
/// station after a stall, and the picture is loaded only on a change of
/// title: the lock screen and the widget lost the logo.
struct StationArtworkTests {
    @Test("the same station keeps its picture, another one does not")
    func theTable() {
        #expect(PlayerViewModel.keepsStationArtwork(of: "radio:a", for: "radio:a"))
        #expect(!PlayerViewModel.keepsStationArtwork(of: "radio:a", for: "radio:b"))
        #expect(!PlayerViewModel.keepsStationArtwork(of: nil, for: "radio:a"))
    }

    /// That a queue rebuilt for the same station keeps the picture is held by
    /// `PlayerViewWiresFenceTests`: here it would race with the load.
    @Test("another station does not start under the picture of the one before, and the loaded picture names its station", .ownStores)
    @MainActor
    func theQueueAsksTheRule() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let station = "radio:picture-\(UUID().uuidString)"
        let model = PlayerViewModel(provider: host, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        let before = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in }
        model.stationArtwork = before
        model.stationArtworkItemId = "radio:before-\(UUID().uuidString)"
        await model.load(item: try await host.fetchItemDetail(itemId: station))
        #expect(model.stationArtwork !== before, "the station starts under another station's picture")
        await eventually("the station's own picture is there") { model.stationArtwork != nil }
        #expect(model.stationArtworkItemId == station, "the picture does not name its station")
    }
}
#endif
