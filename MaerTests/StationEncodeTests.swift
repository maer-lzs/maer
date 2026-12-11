// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A station that does not encode makes no entry among the local choices:
/// read as nil with its stamp it went out as a tombstone and cleared the
/// favourite, or the station entered by hand, on every device.
struct StationEncodeTests {
    private struct Refused: Error {}
    private let station = RadioStation(id: "station-encode", name: "Station", streamURL: "https://stream.example/a")

    @Test("a station that does not encode makes no entry, not a tombstone; one that does makes its entry")
    func aStationThatDoesNotEncodeMakesNoEntry() {
        let none = UserChoiceCloudSync.stationEntry(station, stamp: 5_000, encode: { _ in throw Refused() })
        #expect(none == nil, "a station that did not encode went out as \(String(describing: none))")
        let entry = UserChoiceCloudSync.stationEntry(station, stamp: 5_000)
        #expect(entry?.value != nil && entry?.t == 5_000)
    }

    @Test("the favourites, the stations entered by hand and the heard stations go through the one rule", .needsTheSources)
    func bothLoopsAskTheRule() throws {
        let text = SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/UserChoiceCloudSync.swift")))
        let start = try #require(text.range(of: "func collectLocalEntries("))
        let body = text[start.upperBound...].prefix(6_000)
        #expect(!body.contains("(try? JSONEncoder().encode(station))"), "a loop encodes a station past the rule")
        // The favourites, the stations entered by hand and the heard stations.
        #expect(body.components(separatedBy: "Self.stationEntry(").count - 1 == 3, "not all three loops ask the rule")
    }
}
#endif
