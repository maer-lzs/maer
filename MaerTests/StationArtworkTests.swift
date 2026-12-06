// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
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

    @Test("the queue clears the picture only by the rule, and the loader names its station", .needsTheSources)
    func theQueueAsksTheRule() throws {
        let model = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerViewModel.swift"))
        #expect(model.contains("if !Self.keepsStationArtwork(of: stationArtworkItemId, for: item?.id) { stationArtwork = nil }"))
        let nowPlaying = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerViewModel+NowPlaying.swift"))
        #expect(nowPlaying.contains("self.stationArtworkItemId = stationID"))
    }
}
#endif
