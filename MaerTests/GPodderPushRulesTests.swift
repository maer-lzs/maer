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

    /// What of an episode action the witness reads.
    private struct Sent: Decodable {
        let podcast: String
        let position: Int
    }
}
#endif
