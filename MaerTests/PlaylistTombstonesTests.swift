// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The deletion marks of the playlists never read as empty because one
/// entry or the whole value does not read (rule 11): every number is a
/// moment, an entry of another kind stays as it lay, and a value that is
/// no dictionary is set aside before a write.
@MainActor
struct PlaylistTombstonesTests {
    private static let key = "maerPlaylistTombstones"
    private static let aside = "maerPlaylistTombstones.unread"

    /// A store on rows and settings of its own, the settings holding `raw`
    /// as the marks an earlier run left.
    private func device(_ raw: Any, _ body: (MaerPlaylists, UserDefaults) throws -> Void) throws {
        let folder = try OwnFolder()
        let settings = OwnDefaults([Self.key: raw])
        defer { folder.remove(); settings.remove() }
        try body(MaerPlaylists(database: folder.database(), defaults: settings.defaults), settings.defaults)
    }

    @Test("the rule: every number reads as a moment, an entry of another kind is kept as it lay")
    func theRule() {
        let raw: [String: Any] = ["a": NSNumber(value: 1.5), "b": NSNumber(value: 2), "odd": "not a moment"]
        #expect(PlaylistTombstones.marks(raw) == ["a": 1.5, "b": 2], "an odd entry took the marks with it")
        let written = PlaylistTombstones.merged(["a": 1.5, "c": 3], over: raw)
        #expect(written["odd"] as? String == "not a moment", "a write threw an entry away it could not read")
        #expect(written["c"] as? Double == 3 && written["a"] as? Double == 1.5)
    }

    @Test("marks kept as whole numbers read as marks")
    func wholeNumbersRead() throws {
        try device(["gone": 1_700_000_000]) { store, _ in
            #expect(store.tombstones == ["gone": 1_700_000_000], "marks as whole numbers read as none")
        }
    }

    @Test("deleting a list keeps the marks before and an entry of another kind")
    func aDeleteKeepsWhatItCannotRead() throws {
        try device(["one": 1.0, "two": 2.0, "odd": "not a moment"]) { store, settings in
            let list = store.create(name: "Gone")
            store.delete(playlistId: list.id)
            let stored = settings.dictionary(forKey: Self.key) ?? [:]
            #expect(Set(stored.keys) == ["one", "two", list.id, "odd"], "the delete lost marks: \(stored.keys.sorted())")
            #expect(stored["odd"] as? String == "not a moment")
            #expect(store.tombstones["one"] == 1 && store.tombstones["two"] == 2)
        }
    }

    @Test("the marks a merge writes, and those a change of owner writes, keep an entry they could not read")
    func aMergeKeepsWhatItCannotRead() throws {
        try device(["one": 1.0, "odd": "not a moment"]) { store, settings in
            store.apply(merged: [:], rescued: [], tombstones: ["two": 2], rescueName: { $0.name })
            #expect(store.tombstones == ["two": 2])
            #expect((settings.dictionary(forKey: Self.key) ?? [:])["odd"] as? String == "not a moment", "the merge wrote an unread entry away")
        }
        try device(["one": 1.0, "odd": "not a moment"]) { store, settings in
            #expect(store.follow(owner: "account-a") && store.follow(owner: "account-b"))
            #expect(store.tombstones.isEmpty, "the new owner carries the marks of the one before")
            #expect((settings.dictionary(forKey: Self.key) ?? [:])["odd"] as? String == "not a moment", "the change of owner wrote an unread entry away")
        }
    }

    @Test("a value that is no dictionary is set aside before the new marks are written")
    func aWholeUnreadValueIsSetAside() throws {
        try device("not marks") { store, settings in
            let list = store.create(name: "Gone")
            store.delete(playlistId: list.id)
            #expect(settings.string(forKey: Self.aside) == "not marks", "the unread value was thrown away")
            #expect(store.tombstones[list.id] != nil)
        }
    }
}
#endif
