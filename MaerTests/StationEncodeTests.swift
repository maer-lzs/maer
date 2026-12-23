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
        func holds(_ station: RadioStation, in defaults: UserDefaults) -> Bool {
            switch self {
            case .favorite: RadioStore.favorites(defaults: defaults).contains { $0.id == station.id }
            case .manual: RadioStore.manualStations(defaults: defaults).contains { $0.id == station.id }
            case .recent: RadioStore.recents(defaults: defaults).contains { $0.id == station.id }
            }
        }
        @MainActor
        func note(_ station: RadioStation, to sync: UserChoiceCloudSync) {
            switch self {
            case .favorite: sync.noteFavorite(station, added: true)
            case .manual: sync.noteManualStation(station, removed: false)
            case .recent: sync.noteRecentStation(station, removed: false)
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

    /// A station chosen at 5000 while the sync was off, which does not
    /// encode at the round after it is on; `cloud` holds what other devices
    /// said about it.
    @MainActor
    private func roundOverARefusal(_ stock: Stock, _ own: OwnDefaults, _ cloud: UserChoiceFakeCloud) {
        stock.plant(station, in: own.defaults)
        var isOn = false
        let sync = UserChoiceCloudSync(defaults: own.defaults, cloud: cloud, syncEnabled: { isOn },
                                       now: { 5_000 }, idFormSettled: { true })
        stock.note(station, to: sync)
        isOn = true
        sync.stationEncode = { _ in throw Refused() }
        sync.reconcile()
    }

    @Test("a round says nothing about a station that does not encode: no removal goes out, and it stays here", arguments: Stock.allCases)
    @MainActor
    private func theRoundKeepsSilent(_ stock: Stock) {
        let own = OwnDefaults()
        defer { own.remove() }
        let cloud = UserChoiceFakeCloud()
        roundOverARefusal(stock, own, cloud)
        let blob = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        let sent = blob[stock.prefix + station.id]
        #expect(sent == nil, "\(stock): the round sent \(String(describing: sent))")
        #expect(stock.holds(station, in: own.defaults), "\(stock): the station went")
    }

    /// The recents are built from the document as a whole, by a rule of
    /// their own, so the two lists a person keeps stand here.
    @Test("a station that does not encode stays against an older removal of another device and goes with a newer one",
          arguments: [Stock.favorite, .manual], [(4_000.0, true), (6_000.0, false)])
    @MainActor
    private func aRemovalCountsByItsMoment(_ stock: Stock, _ removal: (at: Double, stays: Bool)) {
        let own = OwnDefaults()
        defer { own.remove() }
        let cloud = UserChoiceFakeCloud()
        cloud.storage[UserChoiceCloudSync.blobKey] = [stock.prefix + station.id: UserChoiceEntry(value: nil, t: removal.at).plist]
        roundOverARefusal(stock, own, cloud)
        #expect(stock.holds(station, in: own.defaults) == removal.stays, "\(stock): a removal at \(removal.at)")
    }
}
#endif
