// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A field of a list this build does not know is passed over, never
/// dropped; a new field of its own takes a step of the format.
struct PlaylistUnknownFieldTests {
    /// The keys of a list on the wire, per format of the service. A new
    /// field changes the keys and so asks for the next format here.
    static let keysByFormat: [Int: Set<String>] = [
        1: ["name", "updatedAt", "items", "titles", "snapshots", "device", "nameUpdatedAt", "removed", "added"],
    ]

    private static let full = MaerPlaylistMerge.Entry(
        name: "List", updatedAt: 100, itemIds: ["a"], titles: ["a": "A"], nameUpdatedAt: 90,
        snapshots: ["a": CarriedItem(id: "a", title: "A")], removed: ["c": 80], added: ["a": 70], device: "phone")

    private static let rawWithUnknown: [String: Any] = [
        "name": "List", "updatedAt": 100.0, "items": ["a"], "colour": "blue", "pinnedAt": 5.0,
    ]

    @Test("the keys of a list on the wire are the keys of its format")
    func keysOfTheFormat() {
        let written = Set(KeyValuePlaylistCarrier.payload(of: Self.full, device: "phone").keys)
        #expect(written == Self.keysByFormat[MaerSyncPlaylistWire.format])
        #expect(KeyValuePlaylistCarrier.knownKeys == Self.keysByFormat[MaerSyncPlaylistWire.format])
    }

    @Test("an unknown field read from the key-value store is written back unchanged")
    func keyValuePassesUnknown() throws {
        let entry = try #require(KeyValuePlaylistCarrier.entry(from: Self.rawWithUnknown))
        let back = KeyValuePlaylistCarrier.payload(of: entry, device: "phone")
        #expect(back["colour"] as? String == "blue")
        #expect((back["pinnedAt"] as? NSNumber)?.doubleValue == 5)
    }

    @Test("a known field is never taken from the passed ones")
    func knownFieldsWin() throws {
        var raw = Self.rawWithUnknown
        raw["name"] = "Mine"
        let entry = try #require(KeyValuePlaylistCarrier.entry(from: raw))
        #expect(KeyValuePlaylistCarrier.payload(of: entry, device: nil)["name"] as? String == "Mine")
    }

    @Test("a value that is not JSON is not passed")
    func onlyJSONValues() throws {
        var raw = Self.rawWithUnknown
        raw["blob"] = Data([1, 2])
        let entry = try #require(KeyValuePlaylistCarrier.entry(from: raw))
        #expect(entry.passedFields.dictionary["blob"] == nil)
    }

    @Test("an unknown field in a CloudKit record is written back unchanged")
    func cloudKitPassesUnknown() throws {
        let data = try JSONSerialization.data(withJSONObject: Self.rawWithUnknown)
        let entry = try #require(MaerPlaylistEntryWire.decode(data))
        let back = try #require(try JSONSerialization.jsonObject(with: MaerPlaylistEntryWire.encode(entry)) as? [String: Any])
        #expect(back["colour"] as? String == "blue")
    }

    @Test("the service wire passes nothing over, its format guards the document")
    func serviceDropsUnknown() throws {
        let entry = try #require(KeyValuePlaylistCarrier.entry(from: Self.rawWithUnknown))
        let body = try MaerSyncPlaylistWire.encode(.init(lists: ["l": entry]))
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let list = try #require((object["lists"] as? [String: Any])?["l"] as? [String: Any])
        #expect(list["colour"] == nil)
    }

    @Test("two versions united keep the passed fields of either side")
    func unitedKeepsPassed() throws {
        let theirs = try #require(KeyValuePlaylistCarrier.entry(from: Self.rawWithUnknown))
        var mine = theirs
        mine.passedFields = PassedFields()
        mine.updatedAt = 200
        #expect(MaerPlaylistMerge.unite(mine, theirs, list: "l").passedFields.dictionary["colour"] as? String == "blue")
        mine.updatedAt = 50
        #expect(MaerPlaylistMerge.unite(mine, theirs, list: "l").passedFields.dictionary["colour"] as? String == "blue")
    }

    @Test("passed fields alone are no difference")
    func passedIsNoDifference() throws {
        let theirs = try #require(KeyValuePlaylistCarrier.entry(from: Self.rawWithUnknown))
        var mine = theirs
        mine.passedFields = PassedFields()
        #expect(!MaerPlaylistMerge.differs(mine, theirs))
    }
}
#endif
