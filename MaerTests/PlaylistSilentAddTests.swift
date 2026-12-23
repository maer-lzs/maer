// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Adding several entries at once says when nothing went in: every entry
/// already there, only an endless stream, or a list that is gone. The
/// single add names a gone list too. The sheet says each outcome as it is.
@MainActor
struct PlaylistSilentAddTests {
    /// A store of its own with the list `Silent` holding `ids`.
    private func withList(_ ids: [String], _ body: (MaerPlaylists, String) async throws -> Void) async throws {
        let folder = try OwnFolder()
        let settings = OwnDefaults()
        defer { folder.remove(); settings.remove() }
        let store = MaerPlaylists(database: folder.database(), defaults: settings.defaults)
        try await body(store, store.create(name: "Silent", itemIds: ids).id)
    }

    @Test("only entries already in the list: already there, the list unchanged")
    func onlyPresentEntries() async throws {
        try await withList(["jam:1", "jam:2"]) { store, list in
            #expect(store.add(itemIds: ["jam:1", "jam:2"], to: list) == .alreadyThere)
            #expect(store.playlist(id: list)?.itemIds == ["jam:1", "jam:2"])
        }
    }

    @Test("only an endless stream: not queueable")
    func onlyAStream() async throws {
        try await withList([]) { store, list in
            #expect(store.add(itemIds: ["radio:swr2"], to: list) == .notQueueable)
            #expect(store.playlist(id: list)?.itemIds.isEmpty == true)
        }
    }

    @Test("a list that is gone answers listGone, on the bulk and on the single way")
    func aGoneList() async throws {
        try await withList([]) { store, list in
            store.delete(playlistId: list)
            #expect(store.add(itemIds: ["jam:1"], to: list) == .listGone)
            #expect(store.add(itemId: "jam:1", to: list) == .listGone)
        }
    }

    @Test("a new and a present entry: added, the new one stands in the list")
    func mixed() async throws {
        try await withList(["jam:1"]) { store, list in
            #expect(store.add(itemIds: ["jam:1", "jam:2"], to: list) == .added)
            #expect(store.playlist(id: list)?.itemIds == ["jam:1", "jam:2"])
        }
    }

    @Test("the rule of a show still goes first in the bulk")
    func theRuleGoesFirst() async throws {
        try await withList([]) { store, list in
            // A rule over a show and the same rule again: the second clashes.
            let rule = "\(ItemNamespace.routinePrefix)newest:rss-feed-a"
            #expect(store.add(itemIds: [rule], to: list) == .added)
            #expect(store.add(itemIds: [rule], to: list) == .showHasRule)
        }
    }

    @Test("a bulk that adds nothing leaves a line with its count and its reason; one that adds leaves none")
    func theBulkSpeaks() async throws {
        // Counts no other case adds with: the log is one for all of them.
        let present = (1...17).map { "jam:\($0)" }
        try await withList(present) { store, list in
            let since = Date()
            _ = store.add(itemIds: (101...119).map { "jam:\($0)" }, to: list)
            _ = store.add(itemIds: present, to: list)
            // The log takes a line a moment after it was written.
            var lines: [String] = []
            await eventually("the log holds the line") {
                lines = (try? AppLogLines.library(since: since, prefix: "PLAYLIST bulk add of 1")) ?? []
                return lines.contains { $0.contains("of 17 ") }
            }
            #expect(lines.filter { $0.contains("of 17 ") } == ["PLAYLIST bulk add of 17 entries added none: alreadyThere"])
            #expect(!lines.contains { $0.contains("of 19 ") }, "a bulk that adds leaves a line")
        }
    }

    @Test("every outcome that adds nothing has its sentence")
    func everyOutcomeSpeaks() {
        let name = "List"
        #expect(PlaylistPresenter.text(for: .added, listName: name) == nil)
        #expect(PlaylistPresenter.text(for: .alreadyThere, listName: name) == String(localized: "Already in “\(name)”."))
        #expect(PlaylistPresenter.text(for: .listGone, listName: name) == String(localized: "“\(name)” no longer exists."))
        #expect(PlaylistPresenter.text(for: .notQueueable, listName: name) == String(localized: "This cannot be added to a playlist."))
        #expect(PlaylistPresenter.text(for: .showHasRule, listName: name) == String(localized: "“\(name)” already has a rule for this show. Remove it first to choose another."))
    }
}
#endif
