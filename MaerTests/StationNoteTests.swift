// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A station that does not encode notes nothing on the three ways by hand:
/// as nil with a fresh stamp it went out as a tombstone and cleared the
/// favourite, the station entered by hand or the heard station on every
/// device. A removal stays a tombstone.
@MainActor
struct StationNoteTests {
    private struct Refused: Error {}
    private static let refusing: (RadioStation) throws -> Data = { _ in throw Refused() }
    private let station = RadioStation(id: "radio:rb:note", name: "Note", streamURL: "http://note")

    private enum Way: CaseIterable {
        case favorite, manual, recent
        var prefix: String {
            switch self {
            case .favorite: UserChoiceCatalog.favoritePrefix
            case .manual: UserChoiceCatalog.manualStationPrefix
            case .recent: UserChoiceCatalog.recentStationPrefix
            }
        }
        func note(_ sync: UserChoiceCloudSync, _ station: RadioStation, present: Bool) {
            switch self {
            case .favorite: sync.noteFavorite(station, added: present)
            case .manual: sync.noteManualStation(station, removed: !present)
            case .recent: sync.noteRecentStation(station, removed: !present)
            }
        }
    }

    /// What one device on its own leaves in the cloud for the key.
    private func noted(_ way: Way, present: Bool,
                       encode: ((RadioStation) throws -> Data)? = nil) -> UserChoiceEntry?? {
        let cloud = UserChoiceFakeCloud()
        let own = OwnDefaults()
        defer { own.remove() }
        var clock = 1_000.0
        let sync = UserChoiceCloudSync(defaults: own.defaults, cloud: cloud, syncEnabled: { true },
                                       now: { clock += 1; return clock }, idFormSettled: { true })
        if let encode { sync.stationEncode = encode }
        way.note(sync, station, present: present)
        let blob = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        guard let raw = blob[way.prefix + station.id] else { return .none }
        return .some(UserChoiceEntry.from(plist: raw))
    }

    @Test("a favourite that does not encode notes nothing")
    func favorite() { #expect(noted(.favorite, present: true, encode: Self.refusing) == .none) }

    @Test("a station entered by hand that does not encode notes nothing")
    func manual() { #expect(noted(.manual, present: true, encode: Self.refusing) == .none) }

    @Test("a heard station that does not encode notes nothing")
    func recent() { #expect(noted(.recent, present: true, encode: Self.refusing) == .none) }

    @Test("a removal on each way is still a tombstone, and a station that encodes is noted", arguments: Way.allCases)
    private func removalAndPresence(_ way: Way) {
        let removal = noted(way, present: false)
        #expect(removal != .none && removal??.value == nil, "\(way): the removal went out as \(String(describing: removal))")
        let present = noted(way, present: true)
        #expect(present??.value != nil, "\(way): the station was not noted")
    }

    /// The statement carries the bytes of the encoding handed in, so a way
    /// that encodes by itself is seen.
    @Test("each way by hand encodes its station through the one encoding", arguments: Way.allCases)
    private func oneEncoding(_ way: Way) throws {
        let entry = noted(way, present: true, encode: { Data("marked \($0.id)".utf8) })
        #expect(entry??.value == .data(Data("marked radio:rb:note".utf8)), "\(way): encoded past the one encoding")
    }
}
#endif
