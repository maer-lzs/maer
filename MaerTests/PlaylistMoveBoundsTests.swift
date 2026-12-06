// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A move in an own playlist names places the page computed from the list
/// it drew. When a sync shortened the list in the store meanwhile, a place
/// lay past its end and the store read it unchecked, stopping the app. One
/// rule now says the new order, or nothing when a place is not in the list.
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

    private func store() throws -> (MaerPlaylists, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("move-bounds-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = MaerPlaylists(database: MaerDatabase(path: directory.appendingPathComponent("p.sqlite").path))
        return (store, directory)
    }

    @Test("a move with a place past the end of a list of three stops nothing and changes nothing")
    func aStaleMoveChangesNothing() throws {
        let (store, directory) = try store()
        defer { try? FileManager.default.removeItem(at: directory) }
        let list = store.create(name: "Three", itemIds: ["a", "b", "c"])
        let before = store.playlist(id: list.id)?.updatedAt
        store.move(playlistId: list.id, from: [5], to: 0)
        #expect(store.playlist(id: list.id)?.itemIds == ["a", "b", "c"])
        #expect(store.playlist(id: list.id)?.updatedAt == before, "a refused move stamped the list")
    }

    @Test("a sound move reorders as before")
    func aSoundMoveReorders() throws {
        let (store, directory) = try store()
        defer { try? FileManager.default.removeItem(at: directory) }
        let list = store.create(name: "Three", itemIds: ["a", "b", "c"])
        store.move(playlistId: list.id, from: [0], to: 3)
        #expect(store.playlist(id: list.id)?.itemIds == ["b", "c", "a"])
    }

    @Test("the store reads the titles of a move only through the rule", .needsTheSources)
    func onlyTheRuleReads() throws {
        let store = try FetchAnswerTests.squeezedSource("Sources/Providers/MaerPlaylists.swift")
        #expect(!store.contains("source.map { ids[$0] }"), "a move reads a place unchecked")
        #expect(store.contains("PlaylistMove.reordered("))
    }
}
#endif
