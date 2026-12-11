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
    private func noted(_ way: Way, present: Bool, encodes: Bool) -> UserChoiceEntry?? {
        let cloud = UserChoiceFakeCloud()
        let suite = "station-note-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        var clock = 1_000.0
        let sync = UserChoiceCloudSync(defaults: defaults, cloud: cloud, syncEnabled: { true },
                                       now: { clock += 1; return clock }, idFormSettled: { true })
        if !encodes { sync.stationEncode = { _ in throw Refused() } }
        way.note(sync, station, present: present)
        let blob = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        guard let raw = blob[way.prefix + station.id] else { return .none }
        return .some(UserChoiceEntry.from(plist: raw))
    }

    @Test("a favourite that does not encode notes nothing")
    func favorite() { #expect(noted(.favorite, present: true, encodes: false) == .none) }

    @Test("a station entered by hand that does not encode notes nothing")
    func manual() { #expect(noted(.manual, present: true, encodes: false) == .none) }

    @Test("a heard station that does not encode notes nothing")
    func recent() { #expect(noted(.recent, present: true, encodes: false) == .none) }

    @Test("a removal on each way is still a tombstone, and a station that encodes is noted", arguments: Way.allCases)
    private func removalAndPresence(_ way: Way) {
        let removal = noted(way, present: false, encodes: true)
        #expect(removal != .none && removal??.value == nil, "\(way): the removal went out as \(String(describing: removal))")
        let present = noted(way, present: true, encodes: true)
        #expect(present??.value != nil, "\(way): the station was not noted")
    }

    @Test("one encoding of a station in the choices", .needsTheSources)
    func oneEncodingSite() throws {
        let text = SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/UserChoiceCloudSync.swift")))
        #expect(text.components(separatedBy: "JSONEncoder()").count - 1 == 1, "more than one place encodes a station")
        #expect(text.contains("func encodeStation("), "the one encoding has no name")
    }
}
#endif
