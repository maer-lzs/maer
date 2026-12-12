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
/// single add names a gone list too. The sheet reads these outcomes as an
/// add (`PlaylistPresenter.sheetOutcome`).
@MainActor
struct PlaylistSilentAddTests {
    private func fresh() -> MaerPlaylists {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("silent-add-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return MaerPlaylists(database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path))
    }

    @Test("only entries already in the list: already there, the list unchanged")
    func onlyPresentEntries() {
        let store = fresh()
        let list = store.create(name: "Silent", itemIds: ["jam:1", "jam:2"])
        let outcome = store.add(itemIds: ["jam:1", "jam:2"], to: list.id)
        #expect(outcome == .alreadyThere)
        #expect(store.playlist(id: list.id)?.itemIds == ["jam:1", "jam:2"])
        store.delete(playlistId: list.id)
    }

    @Test("only an endless stream: not queueable")
    func onlyAStream() {
        let store = fresh()
        let list = store.create(name: "Silent")
        #expect(store.add(itemIds: ["radio:swr2"], to: list.id) == .notQueueable)
        store.delete(playlistId: list.id)
    }

    @Test("a list that is gone answers listGone, on the bulk and on the single way")
    func aGoneList() {
        let store = fresh()
        let list = store.create(name: "Silent")
        store.delete(playlistId: list.id)
        #expect(store.add(itemIds: ["jam:1"], to: list.id) == .listGone)
        #expect(store.add(itemId: "jam:1", to: list.id) == .listGone)
    }

    @Test("a new and a present entry: added, the new one stands in the list")
    func mixed() {
        let store = fresh()
        let list = store.create(name: "Silent", itemIds: ["jam:1"])
        #expect(store.add(itemIds: ["jam:1", "jam:2"], to: list.id) == .added)
        #expect(store.playlist(id: list.id)?.itemIds == ["jam:1", "jam:2"])
        store.delete(playlistId: list.id)
    }

    @Test("the rule of a show still goes first in the bulk")
    func theRuleGoesFirst() {
        let store = fresh()
        let list = store.create(name: "Silent")
        // A rule over a show and the same rule again: the second clashes.
        let rule = "\(ItemNamespace.routinePrefix)newest:rss-feed-a"
        #expect(store.add(itemIds: [rule], to: list.id) == .added)
        #expect(store.add(itemIds: [rule], to: list.id) == .showHasRule)
        store.delete(playlistId: list.id)
    }

    @Test("a bulk that adds nothing says so in a log line", .needsTheSources)
    func theBulkSpeaks() throws {
        let text = SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Providers/MaerPlaylists.swift")))
        let start = try #require(text.range(of: "func add(itemIds: [String]"))
        let body = text[start.upperBound...].prefix(1_500)
        #expect(body.contains("Logger.library.notice(\"PLAYLIST bulk add"), "the bulk adds nothing without a line")
    }

    @Test("the single way says the sentence of before for every outcome, and the sheet reads the new bulk outcomes as before")
    func nothingVisibleChanges() {
        let name = "List"
        #expect(PlaylistPresenter.text(for: .added, listName: name) == nil)
        #expect(PlaylistPresenter.text(for: .alreadyThere, listName: name) == String(localized: "Already in “\(name)”."))
        #expect(PlaylistPresenter.text(for: .notQueueable, listName: name) == String(localized: "This cannot be added to a playlist."))
        #expect(PlaylistPresenter.text(for: .listGone, listName: name) == String(localized: "This cannot be added to a playlist."))
        #expect(PlaylistPresenter.text(for: .showHasRule, listName: name) == String(localized: "“\(name)” already has a rule for this show. Remove it first to choose another."))
        for outcome in [MaerPlaylists.AddOutcome.alreadyThere, .notQueueable, .listGone] {
            #expect(PlaylistPresenter.sheetOutcome(outcome) == .added)
        }
        for outcome in [MaerPlaylists.AddOutcome.added, .limitReached(limit: 5), .showHasRule] {
            #expect(PlaylistPresenter.sheetOutcome(outcome) == outcome)
        }
    }
}
#endif
