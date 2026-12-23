// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A move in an own playlist names places the page computed from the list
/// it drew. A sync may have shortened the list in the store meanwhile, so
/// one rule says the new order, or nothing when a place is not in the list.
@MainActor
struct PlaylistMoveBoundsTests {
    @Test("the rule: forward, backward and to the end as before; a place past the end gives nothing")
    func theRule() {
        let ids = ["a", "b", "c", "d"]
        #expect(PlaylistMove.reordered(ids, from: [0], to: 3) == ["b", "c", "a", "d"])
        #expect(PlaylistMove.reordered(ids, from: [3], to: 0) == ["d", "a", "b", "c"])
        #expect(PlaylistMove.reordered(ids, from: [1], to: 4) == ["a", "c", "d", "b"])
        #expect(PlaylistMove.reordered(ids, from: [0, 2], to: 4) == ["b", "d", "a", "c"])
        #expect(PlaylistMove.reordered(ids, from: [1], to: 99) == ["a", "c", "d", "b"], "a destination past the end is the end")
        #expect(PlaylistMove.reordered(ids, from: [4], to: 0) == nil)
        #expect(PlaylistMove.reordered(ids, from: [1, 7], to: 0) == nil)
        #expect(PlaylistMove.reordered(ids, from: [], to: 0) == nil)
    }

    private func withStore(_ body: (MaerPlaylists) -> Void) throws {
        let folder = try OwnFolder()
        let settings = OwnDefaults()
        defer { folder.remove(); settings.remove() }
        body(MaerPlaylists(database: folder.database(), defaults: settings.defaults))
    }

    @Test("a move with a place past the end of a list of three stops nothing and changes nothing")
    func aStaleMoveChangesNothing() throws {
        try withStore { store in
            let list = store.create(name: "Three", itemIds: ["jam:1", "jam:2", "jam:3"])
            let before = store.playlist(id: list.id)
            for places in [IndexSet([5]), IndexSet([1, 5])] {
                store.move(playlistId: list.id, from: places, to: 0)
                #expect(store.playlist(id: list.id) == before, "a refused move of \(Array(places)) changed or stamped the list")
            }
        }
    }

    @Test("a sound move reorders the list and stamps it")
    func aSoundMoveReorders() throws {
        try withStore { store in
            let list = store.create(name: "Three", itemIds: ["jam:1", "jam:2", "jam:3"])
            store.move(playlistId: list.id, from: [0], to: 3)
            #expect(store.playlist(id: list.id)?.itemIds == ["jam:2", "jam:3", "jam:1"])
            #expect((store.playlist(id: list.id)?.updatedAt ?? 0) > list.updatedAt)
        }
    }
}
#endif
