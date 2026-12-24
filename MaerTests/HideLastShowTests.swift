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

    /// The gesture on the tile, over the one mirrored show. The pass that
    /// removes keeps the refused write (case 2).
    @Test("6: the hide of the tile takes the write that may empty", .ownStores)
    func theTileHidesTheOnlyShow() async throws {
        try await OwnPodcastStore.run { subs in
            let feed = "https://mirror.example/only.xml"
            subs._testFeedFetcher = { _ in .show(OwnPodcastStore.show(feed)) }
            let answer = await subs.subscribeUnlessOnServer(urlString: feed, notesCloud: false, isSingleUserAct: false,
                                                            mirror: .init(origin: "pinchflat:mirror.example") { true })
            try #require(answer == .subscribed && subs.isMirrored(feedURL: feed))
            await subs.awaitPendingWrites()
            let before = await subs._testRowCounts()
            try #require(before?.shows == 1, "the precondition: the show stands in the rows")
            PinchflatSync.hide(feedURL: feed, title: "Only")
            await subs.awaitPendingWrites()
            let after = await subs._testRowCounts()
            #expect(subs.shows.isEmpty && after?.shows == 0, "the empty list was refused, the row stayed")
            #expect(PinchflatSync.hiddenFeeds() == [feed], "the next pass would bring it back")
        }
    }

    /// The pass itself, against a server whose list names only a hidden
    /// channel: a wrong list may not take the person's last show for good.
    @Test("7: a mirror pass whose list no longer names the only show leaves its row", .ownStores)
    func thePassLeavesTheRowOfTheOnlyShow() async throws {
        let hidden = "https://mirror.example/hidden.xml"
        let server = try await LoopbackServer.start { request in
            guard request.path == "/sources/opml" else { return .answer(.status(404)) }
            return .answer(.file(Data(#"""
                <?xml version="1.0"?><opml version="2.0"><body><outline type="rss" text="Hidden" xmlUrl="\#(hidden)"/></body></opml>
                """#.utf8), type: "text/xml"))
        }
        defer { server.stop() }
        try await OwnPodcastStore.run { subs in
            AppStorageKeys.set(true, for: AppStorageKeys.pinchflatEnabled)
            PinchflatClient.setServer(url: server.url(), routeToken: nil, user: nil, password: nil)
            let feed = "https://mirror.example/only.xml"
            subs._testFeedFetcher = { _ in .show(OwnPodcastStore.show(feed)) }
            let answer = await subs.subscribeUnlessOnServer(urlString: feed, notesCloud: false, isSingleUserAct: false,
                                                            mirror: .init(origin: PinchflatMirror.originTag(host: "127.0.0.1")) { true })
            try #require(answer == .subscribed && subs.isMirrored(feedURL: feed))
            PinchflatSync.hide(feedURL: hidden)
            await subs.awaitPendingWrites()
            try await PinchflatSync.mirror()
            await subs.awaitPendingWrites()
            try #require(server.requests.map(\.path) == ["/sources/opml"], "the precondition: the pass asked the server")
            #expect(subs.shows.isEmpty, "the precondition: the pass took the show from the group")
            let after = await subs._testRowCounts()
            #expect(after?.shows == 1, "the pass emptied the rows")
        }
    }
}
#endif
