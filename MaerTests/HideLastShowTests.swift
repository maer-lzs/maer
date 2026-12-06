// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Hiding a mirrored channel is the person's own act. When it was the only
/// show, the empty list is written; before, the write was refused and the
/// show came back at the next start. The mirror pass removing a show stays
/// refused when it would empty the list.
@MainActor
struct HideLastShowTests {
    private static func show(_ name: String) -> PodcastShow {
        let url = "https://feeds.example.org/\(name).xml"
        let key = PodcastIdentity.feedKey(url)
        return PodcastShow(id: "feed:\(key)", title: name, author: nil, artworkURL: nil,
                           description: nil, feedURL: url,
                           episodes: [PodcastEpisode(guid: "rss:\(key):1", title: "Folge", audioURL: "https://feeds.example.org/\(name)/1.mp3",
                                                     pubDate: 1000, duration: 600)])
    }

    /// A store of its own on its own database, and how to start it again.
    private struct Bench {
        let folder: URL
        let suite: String
        let defaults: UserDefaults
        let database: MaerDatabase

        init(_ stock: [PodcastShow]) async throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("hide-last-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            suite = "hide-last-\(UUID().uuidString)"
            defaults = try #require(UserDefaults(suiteName: suite))
            database = MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path)
            try await PodcastRowStore(connection: try database.connection()).replaceAll(stock)
        }

        func start() async -> PodcastSubscriptions {
            let subs = PodcastSubscriptions(fileURL: folder.appendingPathComponent("podcast_subscriptions.json"),
                                            database: database, defaults: defaults, isTheApp: false)
            await subs.ensureLoaded()
            return subs
        }

        func rows() async throws -> [String] {
            try await PodcastRowStore(connection: try database.connection()).loadAll().map(\.title).sorted()
        }

        func clear() {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: suite)
        }
    }

    @Test("1: the only show, hidden, is gone from memory, from the rows and after a new start")
    func theOnlyShowHiddenIsGone() async throws {
        let only = Self.show("only")
        let bench = try await Bench([only])
        defer { bench.clear() }
        let subs = await bench.start()
        subs.hideMirrored(feedURL: only.feedURL)
        await subs.awaitPendingWrites()
        #expect(subs.shows.isEmpty)
        #expect(try await bench.rows() == [], "the empty list was refused, the row stayed")
        #expect(await bench.start().shows.isEmpty, "the hidden show came back at the new start")
    }

    @Test("2: the mirror pass removing the only show stays refused")
    func thePassRemovingTheOnlyShowIsRefused() async throws {
        let only = Self.show("only-pass")
        let bench = try await Bench([only])
        defer { bench.clear() }
        let subs = await bench.start()
        subs.removeMirrored(feedURL: only.feedURL)
        await subs.awaitPendingWrites()
        #expect(try await bench.rows() == ["only-pass"], "the pass emptied the rows")
    }

    @Test("3: one of two hidden, the other stays")
    func oneOfTwoHidden() async throws {
        let a = Self.show("a"), b = Self.show("b")
        let bench = try await Bench([a, b])
        defer { bench.clear() }
        let subs = await bench.start()
        subs.hideMirrored(feedURL: a.feedURL)
        await subs.awaitPendingWrites()
        #expect(subs.shows.map(\.title) == ["b"])
        #expect(try await bench.rows() == ["b"])
        #expect(await bench.start().shows.map(\.title) == ["b"])
    }

    @Test("4: a later empty write of the pass is not covered by the hide")
    func aLaterEmptyPassIsNotCovered() async throws {
        let a = Self.show("a-hidden"), b = Self.show("b-passed")
        let bench = try await Bench([a, b])
        defer { bench.clear() }
        let subs = await bench.start()
        subs.hideMirrored(feedURL: a.feedURL)
        // Later: the hide's write has landed. Both in one window is the
        // known bound of `RowEmptying.atCall`, where the hidden row stays too.
        await subs.awaitPendingWrites()
        subs.removeMirrored(feedURL: b.feedURL)
        await subs.awaitPendingWrites()
        let rows = try await bench.rows()
        #expect(rows == ["b-passed"], "the hide's permission rode along on the pass's empty write: \(rows)")
        #expect(await bench.start().shows.map(\.title) == ["b-passed"])
    }

    @Test("5: the hide holds across two new starts")
    func itHoldsAcrossARestart() async throws {
        let only = Self.show("only-restart")
        let bench = try await Bench([only])
        defer { bench.clear() }
        let first = await bench.start()
        first.hideMirrored(feedURL: only.feedURL)
        await first.awaitPendingWrites()
        let second = await bench.start()
        await second.awaitPendingWrites()
        #expect(second.shows.isEmpty, "back after the first new start")
        #expect(await bench.start().shows.isEmpty, "back after the second new start")
        #expect(try await bench.rows() == [])
    }

    /// Only the person's hide may empty; the pass keeps the refused remove.
    @Test("the hide calls the write that may empty, the mirror pass the one that may not", .needsTheSources)
    func theHideAndThePassTakeTheirOwnWrite() throws {
        let client = try FetchAnswerTests.squeezedSource("Sources/Networking/PinchflatClient.swift")
        let hide = try #require(functionBody(of: "static func hide(feedURL: String, title: String? = nil) {", in: client))
        #expect(hide.contains("PodcastSubscriptions.shared.hideMirrored(feedURL: feedURL)"), "the hide does not take the write that may empty")
        #expect(!hide.contains("removeMirrored"), "the hide still takes the refused remove")
        #expect(client.contains("for feedURL in diff.toUnsubscribe {"))
        #expect(client.components(separatedBy: "hideMirrored(").count == 2, "another path in the client takes the write that may empty")
        let subs = try FetchAnswerTests.squeezedSource("Sources/Providers/PodcastSubscriptions.swift")
        let mirrored = try #require(functionBody(of: "func hideMirrored(feedURL: String) {", in: subs))
        #expect(mirrored.contains("save(emptying: .allowed)"))
        let removed = try #require(functionBody(of: "func removeMirrored(feedURL: String) {", in: subs))
        #expect(!removed.contains(".allowed"), "the pass's remove may empty")
    }
}
#endif
