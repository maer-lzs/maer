// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A podcast left while gpodder is off is left there once it is on again,
/// unless somebody followed it elsewhere since. Every doubt keeps it.
@MainActor
@Suite(.ownStores)
struct GPodderLateUnsubscribeTests {
    /// A gpodder server in memory with a clock of its own, which knows when
    /// each feed was last sent or dropped.
    private final class Server: GPodderSubscriptionTransport {
        var feeds: [String]
        var changed: [String: (isAdded: Bool, at: Int)] = [:]
        /// How far its clock runs ahead of the device's, in seconds.
        var ahead = 0
        /// Whether a change in the very second asked for is left out.
        var leavesOutTheSecond = false
        var answersForEveryDevice = true
        var failure: (any Error)?
        /// The timestamp it names instead of its clock.
        var says: Int?
        private(set) var asked: [Int] = [], removed: [String] = []
        init(_ feeds: [String]) { self.feeds = feeds }

        func subscriptions() async throws -> [String] { feeds }
        func uploadSubscriptions(add: [String], remove: [String]) async throws {
            removed += remove
            feeds = feeds.filter { !remove.contains($0) } + add.filter { !feeds.contains($0) }
        }
        func subscriptionChanges(since: Int) async throws -> GPodderSubscriptionChanges {
            asked.append(since)
            if let failure { throw failure }
            let news = changed.filter { leavesOutTheSecond ? $0.value.at > since : $0.value.at >= since }
            return GPodderSubscriptionChanges(add: news.filter(\.value.isAdded).map(\.key), remove: news.filter { !$0.value.isAdded }.map(\.key),
                                              timestamp: says ?? Int(Date().timeIntervalSince1970) + ahead)
        }
    }

    private static let keep = "https://keep.example/feed.xml", left = "https://left.example/feed.xml"
    private static var form: String { GPodderVisibleSubscriptions.form(left) }

    /// `keep` is followed here and there, `left` was left here an hour ago
    /// while gpodder was off, and the server still lists both.
    private func afterLeaving(knownToTheLastRound: Bool = true,
                              _ body: (PodcastSubscriptions, Server, _ leftAt: Int) async throws -> Void) async throws {
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString, title: "Show \(url.absoluteString)")) }
            _ = await subs.subscribe(urlString: Self.keep, notesCloud: false)
            try #require(subs.shows.map(\.feedURL) == [Self.keep], "the precondition: one feed is followed")
            AppStorageKeys.set(true, for: AppStorageKeys.gpodderUnsubscribesSpent)
            AppStorageKeys.set([GPodderVisibleSubscriptions.form(Self.keep)] + (knownToTheLastRound ? [Self.form] : []),
                               for: AppStorageKeys.gpodderLastSyncedFeeds)
            let leftAt = Int(Date().timeIntervalSince1970) - 3_600
            PodcastSubscriptions.recordUserRemovedFeed(Self.form, leftOffMs: Double(leftAt) * 1000)
            try await body(subs, Server([Self.keep, Self.left]), leftAt)
        }
    }

    private func rounds(_ count: Int, _ server: Server) async throws {
        for _ in 0..<count { _ = try await GPodderSync().syncSubscriptions(server) }
    }

    private func stays(_ subs: PodcastSubscriptions, _ server: Server, _ why: Comment) {
        #expect(server.removed.isEmpty, why)
        #expect(Set(server.feeds) == [Self.keep, Self.left], why)
        #expect(Set(subs.shows.map(\.feedURL)) == [Self.keep, Self.left], why)
        #expect(PodcastSubscriptions.userRemovedFeeds().isEmpty, "the removal still waits for a later subscription")
    }

    nonisolated enum Since: CaseIterable, Sendable { case nothing, sentLongBefore }

    @Test("nobody followed it elsewhere since: it leaves the server too, and does not come back", arguments: Since.allCases, [false, true])
    func itLeavesTheServer(_ since: Since, knownToTheLastRound: Bool) async throws {
        try await afterLeaving(knownToTheLastRound: knownToTheLastRound) { subs, server, leftAt in
            if since == .sentLongBefore { server.changed[Self.left] = (true, leftAt - 60) }
            try await rounds(3, server)
            #expect(server.removed == [Self.left], "removed: \(server.removed)")
            #expect(subs.shows.map(\.feedURL) == [Self.keep])
            #expect(PodcastSubscriptions.userRemovedFeeds().isEmpty, "the removal still waits")
        }
    }

    nonisolated struct Clock: Sendable, CustomTestStringConvertible {
        let ahead: Int, after: Int, leavesOutTheSecond: Bool
        var testDescription: String { "server ahead by \(ahead) s, followed \(after) s after\(leavesOutTheSecond ? ", the second left out" : "")" }
        static let all = [Clock(ahead: 0, after: 600, leavesOutTheSecond: false), Clock(ahead: 1_800, after: 60, leavesOutTheSecond: false),
                          Clock(ahead: -1_800, after: 60, leavesOutTheSecond: false), Clock(ahead: 0, after: 0, leavesOutTheSecond: true)]
    }

    @Test("somebody followed it elsewhere since, by the server's clock: it stays there and comes back here", arguments: Clock.all, [false, true])
    func followedElsewhereSince(_ clock: Clock, knownToTheLastRound: Bool) async throws {
        try await afterLeaving(knownToTheLastRound: knownToTheLastRound) { subs, server, leftAt in
            server.ahead = clock.ahead
            server.leavesOutTheSecond = clock.leavesOutTheSecond
            server.changed[Self.left] = (true, leftAt + clock.ahead + clock.after)
            try await rounds(3, server)
            stays(subs, server, "the server lost a podcast somebody follows")
        }
    }

    nonisolated enum Doubt: CaseIterable, Sendable {
        /// It names the changes of the asking device alone.
        case oneDevice
        /// Its timestamp is no time near the device's.
        case strangeTime
    }

    @Test("an answer that does not tell who follows it since keeps the podcast", arguments: Doubt.allCases)
    func everyDoubtKeeps(_ doubt: Doubt) async throws {
        try await afterLeaving { subs, server, _ in
            switch doubt {
            case .oneDevice: server.answersForEveryDevice = false
            case .strangeTime: server.says = Int(Date().timeIntervalSince1970) * 1000
            }
            try await rounds(3, server)
            stays(subs, server, "a doubt took the podcast")
        }
    }

    @Test("without a readable answer the removal waits: the podcast stays there, does not come back here, and leaves once the server answers",
          arguments: [false, true])
    func anUnreadableAnswerWaits(knownToTheLastRound: Bool) async throws {
        try await afterLeaving(knownToTheLastRound: knownToTheLastRound) { subs, server, _ in
            server.failure = GPodderError.badPayload
            try await rounds(3, server)
            #expect(server.removed.isEmpty, "removed without an answer")
            #expect(subs.shows.map(\.feedURL) == [Self.keep], "it came back while the removal waits")
            #expect(PodcastSubscriptions.userRemovedFeeds() == [Self.form], "the removal is forgotten")
            server.failure = nil
            try await rounds(1, server)
            #expect(server.removed == [Self.left], "the answer came, removed: \(server.removed)")
        }
    }

    @Test("a podcast left while gpodder is on goes at once and asks nothing", arguments: [false, true])
    func onlyWhatWasLeftWhileOffAsks(isOn: Bool) async throws {
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString, title: "Show \(url.absoluteString)")) }
            for feed in [Self.keep, Self.left] { _ = await subs.subscribe(urlString: feed, notesCloud: false) }
            AppStorageKeys.set(true, for: AppStorageKeys.gpodderUnsubscribesSpent)
            AppStorageKeys.set([Self.keep, Self.left].map(GPodderVisibleSubscriptions.form), for: AppStorageKeys.gpodderLastSyncedFeeds)
            AppStorageKeys.gpodderEnabledValue = isOn
            subs.unsubscribe(id: try #require(subs.shows.first { $0.feedURL == Self.left }).id, notesCloud: false)
            let server = Server([Self.keep, Self.left])
            try await rounds(1, server)
            #expect(server.removed == [Self.left])
            #expect(server.asked.isEmpty == isOn, "asked \(server.asked.count) times")
        }
    }

    @Test("a podcast left on another device of the account counts from the moment it was left there, and from the beginning where nobody knows it",
          arguments: [true, false])
    func leftOnAnotherDevice(isKnown: Bool) async throws {
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString)) }
            _ = await subs.subscribe(urlString: Self.left, notesCloud: false)
            let moment = Date().timeIntervalSince1970 * 1000 - 86_400_000
            subs.leftElsewhereMs = { _ in isKnown ? moment : nil }
            await subs.adoptCloudSubscriptions(added: [], removed: [PodcastIdentity.feedKey(Self.left)]).value
            let waiting = GPodderUnsubscribe.waiting(in: AppStorageKeys.store)
            #expect(waiting.map(\.leftOffMs) == [isKnown ? moment : 0], "it counts from \(waiting.map(\.leftOffMs))")
        }
    }

    @Test("the answer about the changes reads whole or not at all", arguments: [
        #"{"add": [], "remove": []}"#, #"{"add": [], "timestamp": 7}"#, #"["https://a.example/f"]"#, "<html></html>", "",
    ])
    func anotherFormIsNoAnswer(_ body: String) throws {
        #expect(throws: GPodderError.self) { try GPodderClient.parseChanges(Data(body.utf8)) }
        let whole = try GPodderClient.parseChanges(Data(#"{"add": ["a"], "remove": ["b"], "update_urls": [], "timestamp": 7}"#.utf8))
        #expect(whole == GPodderSubscriptionChanges(add: ["a"], remove: ["b"], timestamp: 7))
    }
}
#endif
