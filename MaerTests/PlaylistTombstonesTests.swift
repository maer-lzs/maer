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
@Suite(.serialized)
struct PlaylistTombstonesTests {
    private let key = "maerPlaylistTombstones"
    private let aside = "maerPlaylistTombstones.unread"

    private func keeping(_ body: () -> Void) {
        let kept = AppStorageKeys.object(key)
        let keptAside = AppStorageKeys.object(aside)
        body()
        AppStorageKeys.set(kept, for: key)
        AppStorageKeys.set(keptAside, for: aside)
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
    func wholeNumbersRead() {
        keeping {
            AppStorageKeys.set(["gone": 1_700_000_000], for: key)
            #expect(MaerPlaylists.tombstones == ["gone": 1_700_000_000], "marks as whole numbers read as none")
        }
    }

    @Test("a delete over an entry of another kind keeps the marks before and the entry")
    func aDeleteKeepsWhatItCannotRead() {
        keeping {
            AppStorageKeys.set(["one": 1.0, "two": 2.0, "odd": "not a moment"], for: key)
            // What `delete` does: read the marks, add one, write them.
            var marks = MaerPlaylists.tombstones
            marks["three"] = 3
            MaerPlaylists.tombstones = marks
            let stored = AppStorageKeys.dictionary(key) ?? [:]
            #expect(Set(stored.keys) == ["one", "two", "three", "odd"], "the delete lost marks: \(stored.keys.sorted())")
            #expect(stored["odd"] as? String == "not a moment")
        }
    }

    @Test("the marks a merge or a change of owner writes keep an entry they could not read")
    func aMergeKeepsWhatItCannotRead() {
        keeping {
            AppStorageKeys.set(["one": 1.0, "odd": "not a moment"], for: key)
            // What `apply(merged:…)` and the change of owner do: write the
            // whole marks they hold, without reading the stored ones.
            MaerPlaylists.tombstones = ["two": 2]
            #expect((AppStorageKeys.dictionary(key) ?? [:])["odd"] as? String == "not a moment", "the merge wrote an unread entry away")
        }
    }

    @Test("a value that is no dictionary is set aside before the new marks are written")
    func aWholeUnreadValueIsSetAside() {
        keeping {
            AppStorageKeys.set("not marks", for: key)
            MaerPlaylists.tombstones = ["three": 3]
            #expect(AppStorageKeys.object(aside) as? String == "not marks", "the unread value was thrown away")
            #expect((AppStorageKeys.dictionary(key) ?? [:])["three"] as? Double == 3)
        }
    }
}
#endif
