// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVKit
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Maer

/// What the cross check against the other platforms found in iOS: a
/// listening event before the books tab's first load is caught up, the
/// book page and the history page follow every event, an unreadable
/// history says so instead of "nothing yet", a stamp register of the wrong
/// form is not overwritten, an unreadable keychain entry is said once per
/// run, and an archive.org answer to another query is refused. The large
/// player's AirPlay mark keeps no colour of its own for a route in use.
@MainActor
struct SliceTwoCTests {
    static func source(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8))
    }

    // MARK: A listening event before the first load

    @Test("an event before the first load is kept and caught up once after it; after the load every event acts at once")
    func catchUp() {
        var rule = RevisionCatchUp()
        let early = rule.bump(loaded: false)
        let caughtUp = rule.loaded()
        let again = rule.loaded()
        let late = rule.bump(loaded: true)
        let afterLate = rule.loaded()
        #expect(!early, "nothing loaded yet: no rebuild from an empty cache")
        #expect(caughtUp, "the load catches the kept event up")
        #expect(!again, "caught up once")
        #expect(late)
        #expect(!afterLate, "an event after the load leaves nothing to catch up")
    }

    // MARK: Unreadable is not empty

    @Test("a history whose rows cannot be read says so; the page does not call it empty")
    func unreadableHistory() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let database = own.database()
        let connection = try database.connection()
        try await connection.execute("CREATE TABLE listen_history (other TEXT)")
        try await connection.execute("INSERT INTO listen_history (other) VALUES ('x')")
        _ = try await connection.checkpoint()
        let history = ListenHistory(database: database, identity: { nil })
        let entries = await history.historyOffMain(.book)
        #expect(entries.isEmpty)
        #expect(history.rowsUnread, "an unreadable history reads as empty")
        for loaded in [false, true] {
            for isEmpty in [false, true] {
                #expect(ListenHistoryScreen.face(unread: true, loaded: loaded, isEmpty: isEmpty) == .unreadable)
            }
        }
        #expect(ListenHistoryScreen.face(unread: false, loaded: true, isEmpty: true) == .empty)
        #expect(ListenHistoryScreen.face(unread: false, loaded: false, isEmpty: true) == .rows, "called empty before the first read")
        #expect(ListenHistoryScreen.face(unread: false, loaded: true, isEmpty: false) == .rows)
    }

    // MARK: A stamp register of the wrong form

    @Test("a stamp register of the wrong form is set aside by the next stamp, and the stamps begin anew; one of the right form stamps as before")
    func wrongFormIsSetAside() throws {
        let torn = OwnStores(), whole = OwnStores()
        defer { torn.remove(); whole.remove() }
        let defaults = torn.defaults, clean = whole.defaults
        let key = MusicServerStampBook.storageKey, aside = CorruptStore.asideKey(MusicServerStampBook.storageKey)
        defaults.set("https://music.example", forKey: AppStorageKeys.subsonicServerURL)
        defaults.set(["sub:song:1": 7], forKey: key)
        let since = Date()
        MusicServerStampBook.stamp("sub:song:2", kind: .history, in: defaults)
        #expect(defaults.dictionary(forKey: aside) as? [String: Int] == ["sub:song:1": 7], "the register nobody could read is gone")
        #expect(try !AppLogLines.library(since: since, prefix: "MUSIC server stamps unreadable").isEmpty, "the wrong form passes without a line")
        #expect(defaults.dictionary(forKey: key) as? [String: [String: String]] != nil, "no stamp is kept on this device any more")

        // What the next start reads: the same settings through another object.
        let next = OwnStores()
        defer { next.remove() }
        for (name, value) in [(key, defaults.object(forKey: key)), (aside, defaults.object(forKey: aside))] {
            next.defaults.set(value, forKey: name)
        }
        next.defaults.set("https://other.example", forKey: AppStorageKeys.subsonicServerURL)
        #expect(MusicServerStampBook.isElsewhere("sub:song:2", kind: .history, in: next.defaults),
                "after the start the song counts as one of the server set up now")
        MusicServerStampBook.stamp("sub:song:3", kind: .history, in: next.defaults)
        #expect(next.defaults.dictionary(forKey: aside) as? [String: Int] == ["sub:song:1": 7], "a later stamp takes the place of what was set aside")

        clean.set("https://music.example", forKey: AppStorageKeys.subsonicServerURL)
        MusicServerStampBook.stamp("sub:song:2", kind: .history, in: clean)
        #expect(clean.dictionary(forKey: key) != nil)
        #expect(clean.object(forKey: aside) == nil, "a register that reads was set aside")
    }

    // MARK: The lock not readable

    @Test("an unreadable keychain entry is said once per run and key, not at every read", .ownStores)
    func onceAKey() throws {
        var once = FailureOnce()
        let first = once.first("premium.a")
        let second = once.first("premium.a")
        let other = once.first("premium.b")
        #expect(first)
        #expect(!second)
        #expect(other)
        let own = try #require(OwnStores.current)
        let key = "witness.\(UUID().uuidString)"
        KeychainStore.save("a value", forKey: key)
        own.keychain.lock()
        let since = Date()
        for _ in 0..<3 { #expect(KeychainStore.load(forKey: key) == nil) }
        let said = try AppLogLines.library(since: since, prefix: "keychain read for \(key) failed")
        #expect(said.count == 1, "every read of an unreadable entry writes its line: \(said.count)")
    }

    // MARK: An answer to another query

    @Test("an archive.org answer is checked against its query: the collection, and a shelf's subject as a word")
    func scrapeAnswer() {
        let shelf = "collection:georgeblood AND subject:\"Jazz\" AND mediatype:(audio)"
        let union = "collection:georgeblood AND subject:(\"Jazz\" OR \"Blues\") AND mediatype:(audio)"
        let own = [(collections: ["georgeblood", "78rpm"], subjects: ["Jazz", "Dance band"])]
        #expect(!ScrapeAnswerCheck.foreign(query: shelf, items: own))
        #expect(ScrapeAnswerCheck.foreign(query: shelf, items: own + [(collections: ["opensource_audio"], subjects: ["Jazz"])]),
                "another collection")
        #expect(ScrapeAnswerCheck.foreign(query: shelf, items: [(collections: ["georgeblood"], subjects: ["Polka"])]),
                "the shelf's subject is missing")
        #expect(ScrapeAnswerCheck.foreign(query: shelf, items: [(collections: ["georgeblood"], subjects: ["Jazzercise"])]),
                "the subject only as part of a word")
        #expect(!ScrapeAnswerCheck.foreign(query: union, items: [(collections: ["georgeblood"], subjects: ["blues"])]))
        #expect(!ScrapeAnswerCheck.foreign(query: "collection:netlabels AND mediatype:(audio)",
                                           items: [(collections: ["netlabels"], subjects: [])]))
        #expect(!ScrapeAnswerCheck.foreign(query: shelf, items: []), "an empty answer is a clean answer")
    }

    @Test("the scrape asks for the collection and refuses a foreign answer as a whole, with a line")
    func scrapeWiring() throws {
        let query = "collection:netlabels AND mediatype:(audio)"
        let url = try #require(CatalogStockFetch.scrapeURL(query: query, cursor: nil))
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "fields" }?.value
        #expect(fields?.split(separator: ",").contains("collection") == true, "without its collection no answer can be checked")
        func answer(_ collection: String) -> Data {
            Data(#"{"items": [{"identifier": "a", "title": "A", "collection": ["netlabels"]}, {"identifier": "b", "title": "B", "collection": ["\#(collection)"]}], "total": 2}"#.utf8)
        }
        #expect(try CatalogStockFetch.slice(from: answer("netlabels"), query: query).entries.count == 2)
        let since = Date()
        #expect(throws: URLError.self) { try CatalogStockFetch.slice(from: answer("opensource_audio"), query: query) }
        let said = try AppLogLines.library(since: since, prefix: "CATALOGSTOCK answer refused")
        #expect(!said.isEmpty)
    }

    // MARK: The large player's AirPlay mark

    /// That nobody hands the mark a second colour is held by
    /// `SurfacePlaceFenceTests` in `tools/fences`.
    @Test("the AirPlay mark keeps its one colour for a route in use")
    func largePlayerAirPlay() async throws {
        try await DrawnSurface.inWindow(AirPlayButton(tintColor: .white), size: CGSize(width: 44, height: 44)) { window in
            await eventually("the mark stands in the window") {
                window.layoutIfNeeded()
                return !DrawnSurface.views(AVRoutePickerView.self, in: window).isEmpty
            }
            let mark = try #require(DrawnSurface.views(AVRoutePickerView.self, in: window).first)
            #expect(mark.tintColor == .white && mark.activeTintColor == .white)
        }
    }
}
#endif
