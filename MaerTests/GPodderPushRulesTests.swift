// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The first witnesses gpodder has for POSITIONS (every older one is about
/// subscriptions or payload decoding): the real-time throttle that a failed
/// push must not eat, and the batch cursor that must not skip a position
/// written while the batch was on its way.
struct GPodderPushRulesTests {
    @Test("a failed push does not use up the window: the next one within 8 s goes through")
    func aFailedPushDoesNotEatTheWindow() {
        var throttle = GPodderPushRules.Throttle()
        #expect(throttle.shouldPush("rss:a", position: 100, nowMs: 10_000))
        throttle.noteAttempt("rss:a", position: 100, nowMs: 10_000)
        // While the attempt stands, a near tick within the window waits.
        #expect(!throttle.shouldPush("rss:a", position: 101, nowMs: 13_000), "coalesced, as before")
        // The attempt failed: the window is free again.
        throttle.noteFailure("rss:a", position: 100, nowMs: 10_000)
        #expect(throttle.shouldPush("rss:a", position: 101, nowMs: 13_000), "the next one within 8 s goes out")
    }

    @Test("a successful push holds the window, a big jump opens it")
    func aSuccessfulPushKeepsTheWindow() {
        var throttle = GPodderPushRules.Throttle()
        throttle.noteAttempt("rss:a", position: 100, nowMs: 10_000)
        #expect(!throttle.shouldPush("rss:a", position: 102, nowMs: 14_000))
        #expect(throttle.shouldPush("rss:a", position: 140, nowMs: 14_000), "a seek is not a tick")
        #expect(throttle.shouldPush("rss:a", position: 102, nowMs: 18_000), "the window passed")
        #expect(throttle.shouldPush("rss:b", position: 100, nowMs: 10_000), "another episode has its own window")
    }

    @Test("the rollback hits only its own attempt, not a newer one")
    func takingBackOnlyRemovesTheOwnMark() {
        var throttle = GPodderPushRules.Throttle()
        throttle.noteAttempt("rss:a", position: 100, nowMs: 10_000)
        throttle.noteAttempt("rss:a", position: 150, nowMs: 11_000)
        // The first attempt fails late: the second one's mark stays.
        throttle.noteFailure("rss:a", position: 100, nowMs: 10_000)
        #expect(!throttle.shouldPush("rss:a", position: 151, nowMs: 12_000))
    }

    @Test("the pointer moves to the gathering time: a state that arose during the batch goes in the next")
    func theCursorMovesToTheGatheringMoment() {
        let gatheredAt = 1_000.0                      // seconds: the batch is gathered
        let writtenDuringTheBatchMs = 1_001.0 * 1000  // a position lands while it is on its way
        let cursorWrittenAt = 1_002.0                 // the old cursor: the moment of writing it
        // The old rule: cursor = now, and the entry is never after it.
        #expect(!GPodderPushRules.isAfterCursor(entryMs: writtenDuringTheBatchMs, cursorSeconds: cursorWrittenAt),
                "this is the skip window the answer named")
        // The rule now: cursor = gathering moment, and the entry goes next time.
        let cursor = GPodderPushRules.cursorAfterPush(gatheredAtSeconds: gatheredAt)
        #expect(GPodderPushRules.isAfterCursor(entryMs: writtenDuringTheBatchMs, cursorSeconds: cursor))
        // And what was gathered is not gathered twice by that: an entry from
        // BEFORE the gathering stays behind the cursor.
        #expect(!GPodderPushRules.isAfterCursor(entryMs: 999.0 * 1000, cursorSeconds: cursor))
    }

    /// The rule as the player meets it: the server refuses the first push,
    /// and the next tick, a second later and one second on, goes out well
    /// within the eight seconds the refused one would have held.
    @Test("a push the server refuses frees the window for the next tick", .ownStores)
    @MainActor
    func aRefusedPushFreesTheWindow() async throws {
        let server = try await OwnPodcastStore.gpodder(episodes: { .status(500) })
        defer { server.stop() }
        OwnPodcastStore.signIn(to: server)
        try #require(GPodderSync.followsTheSubscriptions(on: MaerDatabase.restingShelf, quietly: true),
                     "gpodder rests in this host, so no push goes out")
        try await OwnPodcastStore.run { subs in
            let feed = "https://push.example/feed.xml"
            subs._testFeedFetcher = { _ in .show(OwnPodcastStore.show(feed)) }
            let subscribed = await subs.subscribe(urlString: feed, notesCloud: false)
            try #require(subscribed)
            let episode = try #require(subs.shows.first?.episodes.first?.guid)
            let sync = GPodderSync()
            sync.notePlayback(itemId: episode, position: 100, duration: 1800)
            await eventually("the first push reaches the server") { server.requests.count == 1 }
            await eventually("the next tick goes out", within: .seconds(5)) {
                sync.notePlayback(itemId: episode, position: 101, duration: 1800)
                return server.requests.count > 1
            }
            let bodies = try server.requests.prefix(2).map { try JSONDecoder().decode([Sent].self, from: $0.body) }
            #expect(bodies.map { $0.map(\.position) } == [[100], [101]])
            #expect(bodies.first?.first?.podcast == feed)
        }
    }

    /// The gathering rule over two real rounds: the person hears on while
    /// the first round's upload is on its way, and the second round sends
    /// the later position.
    @Test("a position heard while the upload runs goes out with the next round", .ownStores)
    @MainActor
    func aPositionHeardDuringTheUploadGoesNext() async throws {
        let feed = "https://during.example/feed.xml"
        let episode = try #require(OwnPodcastStore.show(feed).episodes.first?.guid)
        let own = try #require(OwnStores.current)
        let heard: @Sendable (Double) -> Void = { position in
            ListeningStore.store(episode, entry: [position, Date().timeIntervalSince1970 * 1000, 1800], epoch: nil, in: own.defaults)
        }
        let server = try await OwnPodcastStore.gpodder(subscriptions: [feed], episodes: {
            heard(250)
            return .json(#"{"timestamp": 7}"#)
        })
        defer { server.stop() }
        OwnPodcastStore.signIn(to: server)
        try #require(GPodderSync.followsTheSubscriptions(on: MaerDatabase.restingShelf, quietly: true),
                     "gpodder rests in this host, so no round runs")
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { _ in .show(OwnPodcastStore.show(feed)) }
            let subscribed = await subs.subscribe(urlString: feed, notesCloud: false)
            try #require(subscribed)
            heard(100)
            let sync = GPodderSync()
            let first = await sync.reconcile(), second = await sync.reconcile()
            #expect(first.error == nil && second.error == nil)
            let bodies = try server.requests.filter { $0.method == "POST" && $0.path.contains("/episodes/") }
                .map { try JSONDecoder().decode([Sent].self, from: $0.body) }
            #expect(bodies.map { $0.map(\.position) } == [[100], [250]], "the position heard during the upload never goes out")
        }
    }

    nonisolated enum Sender: CaseIterable, Sendable { case whilePlaying, theBatch }

    /// A feed that names too short a length, and an episode heard past it:
    /// with the feed's length beside it another device reads it as finished.
    @Test("a place past the feed's length goes out without a length, and the length a stand names itself comes first",
          .ownStores, arguments: Sender.allCases)
    @MainActor
    func theFeedsLengthOnlyWhileThePlaceIsWithin(_ sender: Sender) async throws {
        let server = try await OwnPodcastStore.gpodder()
        defer { server.stop() }
        OwnPodcastStore.signIn(to: server)
        try #require(GPodderSync.followsTheSubscriptions(on: MaerDatabase.restingShelf, quietly: true),
                     "gpodder rests in this host, so nothing goes out")
        try await OwnPodcastStore.run { subs in
            let feed = "https://short.example/feed.xml"
            // Position, the length known of it, and the total that goes out.
            let stands: [(at: Double, length: Double, total: Int)] = [(600, 0, 0), (700, 700, 700), (50, 0, 60)]
            var show = OwnPodcastStore.show(feed)
            show.episodes = stands.indices.map { index in
                PodcastEpisode(guid: "rss:\(PodcastIdentity.feedKey(feed)):\(index)", title: "Ep \(index)", audioURL: "\(feed)-\(index).mp3",
                               pubDate: 1_700_000_000_000 - Double(index), duration: 60)
            }
            let fetched = show
            subs._testFeedFetcher = { _ in .show(fetched) }
            let subscribed = await subs.subscribe(urlString: feed, notesCloud: false)
            try #require(subscribed)
            let sync = GPodderSync()
            for (episode, stand) in zip(fetched.episodes, stands) {
                switch sender {
                case .whilePlaying:
                    sync.notePlayback(itemId: episode.guid, position: stand.at, duration: stand.length)
                case .theBatch:
                    let entry = ProgressMark.entry(position: stand.at, duration: stand.length, nowMs: Date().timeIntervalSince1970 * 1000)
                    ListeningStore.store(episode.guid, entry: entry, epoch: nil)
                }
            }
            if sender == .theBatch { _ = await sync.reconcile() }
            func sent() throws -> [Sent] {
                try server.requests.filter { $0.method == "POST" && $0.path.contains("/episodes/") }
                    .flatMap { try JSONDecoder().decode([Sent].self, from: $0.body) }
            }
            await eventually("the three stands went out") { (try? sent().count) == 3 }
            let totals = Dictionary(try sent().map { ($0.position, $0.total) }, uniquingKeysWith: { first, _ in first })
            #expect(totals == [600: 0, 700: 700, 50: 60])
        }
    }

    @Test("the newer stand of an episode goes out, the feed's behind the cursor, the server's once, and of two at one moment the feed's")
    func theNewerStandGoesOut() {
        func due(_ feed: [Double]?, _ server: [Double]?, _ feedCursor: Double = 0, _ sentMs: Double? = nil) -> [Double]? {
            GPodderPushRules.due(feed: feed, server: server, feedCursor: feedCursor, sentMs: sentMs)
                .map { [$0.stand[0], $0.isTheServers ? 1 : 0] }
        }
        #expect(due([10, 5_000], [20, 6_000]) == [20, 1])
        #expect(due([10, 6_000], [20, 5_000]) == [10, 0])
        #expect(due([10, 5_000], [20, 5_000]) == [10, 0])
        #expect(due([10, 5_000], nil) == [10, 0])
        #expect(due(nil, [20, 5_000], 9) == [20, 1], "the cursor of the feeds holds a stand of the server")
        #expect(due([10, 5_000], [20, 6_000], 0, 6_000) == nil, "a sent stand gives way to an older one")
        #expect(due(nil, [20, 6_001], 0, 6_000) == [20, 1])
        #expect(due([10, 5_000], nil, 5) == nil)
        #expect(due([10], [20]) == nil && due(nil, nil) == nil, "a stand without a moment goes out")
    }

    /// An episode of a feed that Audiobookshelf holds as well, heard there:
    /// its stand lies under the id of that server. `body` gets the feed's id
    /// and the server's.
    @MainActor
    private func withAnEpisodeOnBothSides(others: [String] = [], _ body: (_ rss: String, _ abs: String, _ sent: () throws -> [Sent]) async throws -> Void) async throws {
        let feed = "https://both.example/feed.xml"
        // The second feed is there from the start: one it does not name would
        // count as unsubscribed on another device.
        let server = try await OwnPodcastStore.gpodder(subscriptions: [feed] + others)
        defer { server.stop() }
        OwnPodcastStore.signIn(to: server)
        try #require(GPodderSync.followsTheSubscriptions(on: MaerDatabase.restingShelf, quietly: true),
                     "gpodder rests in this host, so nothing goes out")
        let rss = try #require(OwnPodcastStore.show(feed).episodes.first?.guid), abs = "abspod:show-120:episode-120"
        ABSPodcastProvider.shared.testBridge(rss: rss, abs: abs, progress: BookProgress(fraction: 0, isFinished: false, lastUpdate: 0))
        defer { ABSPodcastProvider.shared.testBridge(rss: rss, abs: abs, progress: nil) }
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { _ in .show(OwnPodcastStore.show(feed)) }
            let subscribed = await subs.subscribe(urlString: feed, notesCloud: false)
            try #require(subscribed)
            try await body(rss, abs) {
                try server.requests.filter { $0.method == "POST" && $0.path.contains("/episodes/") }
                    .flatMap { try JSONDecoder().decode([Sent].self, from: $0.body) }
            }
        }
    }

    @Test("an episode heard through Audiobookshelf without a network goes out with the next round, once, also after a round that did not know it",
          .ownStores)
    @MainActor
    func whatWaitedForAudiobookshelfGoesWithTheBatch() async throws {
        try await withAnEpisodeOnBothSides { rss, abs, sent in
            ListeningStore.store(rss, entry: [40, 1_700_000_000_000, 1800], epoch: nil)
            ListeningStore.store(abs, entry: [600, 1_760_000_000_000, 1800], epoch: nil)
            // A round sent other stands while the server's shows were not read.
            AppStorageKeys.set(1_770_000_000.0, for: AppStorageKeys.gpodderLastEpisodePush)
            let sync = GPodderSync()
            let first = await sync.reconcile(), second = await sync.reconcile()
            #expect(first.error == nil && second.error == nil)
            let actions = try sent()
            #expect(actions.map(\.position) == [600], "gpodder does not learn the place, or learns it again and again")
            #expect(actions.first?.timestamp == "2025-10-09T08:53:20", "the place travels under another moment than its own")
        }
    }

    @Test("two episodes heard through Audiobookshelf, one of a show the server did not answer for at first: after the next round both are out, once each",
          .ownStores)
    @MainActor
    func aShowReadLaterLosesNoPlace() async throws {
        let feed = "https://later.example/feed.xml"
        try await withAnEpisodeOnBothSides(others: [feed]) { rss, abs, sent in
            let later = try #require(OwnPodcastStore.show(feed).episodes.first?.guid), laterAbs = "abspod:show-later:episode-later"
            let subs = PodcastSubscriptions.shared
            subs._testFeedFetcher = { _ in .show(OwnPodcastStore.show(feed)) }
            let subscribed = await subs.subscribe(urlString: feed, notesCloud: false)
            try #require(subscribed)
            ListeningStore.store(abs, entry: [600, 1_760_000_000_000, 1800], epoch: nil)
            ListeningStore.store(laterAbs, entry: [700, 1_750_000_000_000, 1800], epoch: nil)
            let sync = GPodderSync()
            _ = await sync.reconcile()
            #expect(try sent().count == 1)
            ABSPodcastProvider.shared.testBridge(rss: later, abs: laterAbs, progress: BookProgress(fraction: 0, isFinished: false, lastUpdate: 0))
            defer { ABSPodcastProvider.shared.testBridge(rss: later, abs: laterAbs, progress: nil) }
            _ = await sync.reconcile()
            _ = await sync.reconcile()
            let actions = try sent()
            #expect(actions.map(\.position) == [600, 700], "a place is lost or goes out again")
        }
    }

    @Test("an episode playing through Audiobookshelf goes out under the moment it was heard, not under an older one of its feed", .ownStores)
    @MainActor
    func aPlaceOfAudiobookshelfKeepsItsMoment() async throws {
        try await withAnEpisodeOnBothSides { rss, abs, sent in
            ListeningStore.store(rss, entry: [40, 1_700_000_000_000, 1800], epoch: nil)
            ListeningStore.store(abs, entry: [600, 1_760_000_000_000, 1800], epoch: nil)
            GPodderSync().notePlayback(itemId: abs, position: 600, duration: 1800)
            await eventually("the place went out") { (try? sent().count) == 1 }
            let actions = try sent()
            #expect(actions.first?.timestamp == "2025-10-09T08:53:20", "another device takes the place for an old one")
        }
    }

    /// What of an episode action the witness reads.
    private struct Sent: Decodable {
        let podcast: String
        let position: Int
        let total: Int
        let timestamp: String
    }
}
#endif
