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

    private enum Stock: CaseIterable {
        case favorite, manual, recent
        var prefix: String {
            switch self {
            case .favorite: UserChoiceCatalog.favoritePrefix
            case .manual: UserChoiceCatalog.manualStationPrefix
            case .recent: UserChoiceCatalog.recentStationPrefix
            }
        }
        func plant(_ station: RadioStation, in defaults: UserDefaults) {
            switch self {
            case .favorite: RadioStore.replaceFavorites([station], defaults: defaults)
            case .manual: RadioStore.addManualAdopted(station, defaults: defaults)
            case .recent: RadioStore.replaceRecents([station], times: [station.id: 1], defaults: defaults)
            }
        }
    }

    /// The round encodes with the one encoding of the choices: what it sends
    /// carries the mark of the encoding handed in. A loop that encodes by
    /// itself sends other bytes, or a tombstone where that encoding fails.
    @Test("a round sends the favourites, the stations entered by hand and the heard stations through the one encoding",
          arguments: Stock.allCases)
    @MainActor
    private func theRoundEncodesThroughTheRule(_ stock: Stock) throws {
        let own = OwnDefaults()
        defer { own.remove() }
        stock.plant(station, in: own.defaults)
        let cloud = UserChoiceFakeCloud()
        let sync = UserChoiceCloudSync(defaults: own.defaults, cloud: cloud, syncEnabled: { true },
                                       now: { 1_000 }, idFormSettled: { true })
        sync.stationEncode = { Data("marked \($0.id)".utf8) }
        sync.reconcile()
        let blob = try #require(cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any], "the round sent nothing")
        let raw = try #require(blob[stock.prefix + station.id], "the round did not send the \(stock) station")
        let entry = try #require(UserChoiceEntry.from(plist: raw))
        #expect(entry.value == .data(Data("marked station-encode".utf8)), "\(stock): encoded past the rule")
    }
}
#endif
