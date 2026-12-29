// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Two feeds whose addresses differ only in a parameter the compared form
/// drops (`?pid=1`, `?pid=2`) are two podcasts at the gpodder server: leaving
/// one takes that one alone, and where nobody can say which was meant, none.
@MainActor
@Suite(.ownStores)
struct GPodderSameFormTests {
    private final class Server: GPodderSubscriptionTransport {
        var feeds: [String]
        private(set) var removed: [String] = []
        init(_ feeds: [String]) { self.feeds = feeds }
        func subscriptions() async throws -> [String] { feeds }
        func uploadSubscriptions(add: [String], remove: [String]) async throws {
            removed += remove
            feeds = feeds.filter { !remove.contains($0) } + add.filter { !feeds.contains($0) }
        }
    }

    private nonisolated static let keep = "https://keep.example/feed.xml"
    private nonisolated static let one = "https://both.example/feed.xml?pid=1", two = "https://both.example/feed.xml?pid=2"
    private static var form: String { GPodderVisibleSubscriptions.form(one) }

    /// `keep` and `followed` are followed here, and the last round knew both.
    private func device(following followed: [String], _ body: (PodcastSubscriptions) async throws -> Void) async throws {
        AppStorageKeys.set(true, for: AppStorageKeys.gpodderEnabled)
        AppStorageKeys.set(true, for: AppStorageKeys.gpodderUnsubscribesSpent)
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString, title: "Show \(url.absoluteString)")) }
            for feed in [Self.keep] + followed { _ = await subs.subscribe(urlString: feed, notesCloud: false) }
            try #require(Set(subs.shows.map(\.feedURL)) == Set([Self.keep] + followed), "the precondition: the feeds are followed")
            AppStorageKeys.set([Self.keep, Self.one].map(GPodderVisibleSubscriptions.form), for: AppStorageKeys.gpodderLastSyncedFeeds)
            try await body(subs)
        }
    }

    private func leave(_ feed: String, _ subs: PodcastSubscriptions) throws {
        subs.unsubscribe(id: try #require(subs.shows.first { $0.feedURL == feed }).id, notesCloud: false)
    }

    private func rounds(_ count: Int, _ server: Server) async throws {
        for _ in 0..<count { _ = try await GPodderSync().syncSubscriptions(server) }
    }

    @Test("leaving one of two podcasts that share the compared form takes that one alone, whichever the server names first",
          arguments: [[one, two], [two, one]])
    func onlyTheOneThatWasLeft(listed: [String]) async throws {
        try await device(following: [Self.one]) { subs in
            let server = Server([Self.keep] + listed)
            try leave(Self.one, subs)
            try await rounds(3, server)
            #expect(server.removed == [Self.one], "removed: \(server.removed)")
            #expect(Set(server.feeds) == [Self.keep, Self.two])
            #expect(PodcastSubscriptions.userRemovedFeeds().isEmpty, "the removal still waits")
        }
    }

    @Test("every spelling of the podcast that was left goes: scheme, www, the host in capitals, a closing slash; the other one stays")
    func everySpellingOfTheOne() async throws {
        let spellings = ["https://both.example/feed?pid=1", "http://www.both.example/feed?pid=1", "https://BOTH.example/feed/?pid=1"]
        let other = "https://both.example/feed?pid=2"
        AppStorageKeys.set(true, for: AppStorageKeys.gpodderEnabled)
        try await device(following: [spellings[0]]) { subs in
            AppStorageKeys.set([Self.keep, spellings[0]].map(GPodderVisibleSubscriptions.form), for: AppStorageKeys.gpodderLastSyncedFeeds)
            let server = Server([Self.keep, other] + spellings)
            try leave(spellings[0], subs)
            try await rounds(1, server)
            #expect(Set(server.removed) == Set(spellings), "removed: \(server.removed)")
            #expect(Set(server.feeds) == [Self.keep, other])
        }
    }

    @Test("both left before the next round: both go")
    func bothLeft() async throws {
        try await device(following: [Self.one]) { subs in
            let server = Server([Self.keep, Self.one, Self.two])
            try leave(Self.one, subs)
            _ = await subs.subscribe(urlString: Self.two, notesCloud: false)
            try leave(Self.two, subs)
            try await rounds(2, server)
            #expect(Set(server.feeds) == [Self.keep], "one that was left stayed: \(server.feeds)")
            #expect(subs.shows.map(\.feedURL) == [Self.keep])
        }
    }

    @Test("one address at the server is the podcast that was left, also where it differs in a parameter, and also for a removal of an earlier build",
          arguments: [false, true])
    func oneAddressIsTheOne(ofAnEarlierBuild: Bool) async throws {
        let there = "https://both.example/feed.xml?ref=other"
        try await device(following: ofAnEarlierBuild ? [] : [Self.one]) { subs in
            let server = Server([Self.keep, there])
            if ofAnEarlierBuild { PodcastSubscriptions.recordUserRemovedFeed(Self.form) } else { try leave(Self.one, subs) }
            try await rounds(2, server)
            #expect(server.removed == [there] && server.feeds == [Self.keep], "the podcast that was left stayed")
            #expect(subs.shows.map(\.feedURL) == [Self.keep], "it came back")
        }
    }

    nonisolated enum Unnamed: CaseIterable, Sendable { case removalOfAnEarlierBuild, goneWithoutARemoval }

    @Test("two podcasts at the server and nobody can say which was left: none goes, and one comes back here", arguments: Unnamed.allCases)
    func aDoubtTakesNone(_ unnamed: Unnamed) async throws {
        try await device(following: []) { subs in
            let server = Server([Self.keep, Self.one, Self.two])
            if unnamed == .removalOfAnEarlierBuild { PodcastSubscriptions.recordUserRemovedFeed(Self.form) }
            try await rounds(4, server)
            #expect(server.removed.isEmpty, "removed: \(server.removed)")
            #expect(Set(server.feeds) == [Self.keep, Self.one, Self.two])
            #expect(Set(subs.shows.map(\.feedURL)) == [Self.keep, Self.one], "it did not come back: \(subs.shows.map(\.feedURL))")
            #expect(PodcastSubscriptions.userRemovedFeeds().isEmpty, "the removal waits for a later subscription")
        }
    }

    @Test("a feed dropped on the conflict page goes alone: the address the page shows, in every spelling")
    func theConflictPageDropsWhatItShows() async throws {
        try await device(following: []) { _ in
            let shown = Self.one, spelled = "http://www.both.example/feed.xml?pid=1"
            let snapshot = GPodderSync.conflictSnapshot(serverURLs: [shown, Self.two, spelled], localRaw: [:],
                                                        premiumOptIn: false, leftOnServer: [], reason: { _ in nil })
            try #require(snapshot.serverRaw == [Self.form: shown], "the precondition: the page shows one address")
            let actions = GPodderConflictResolution.resolve(
                local: [], server: [Self.form],
                choices: GPodderConflictResolution.choices(keep: [Self.form: false], local: [], server: [Self.form]))
            try #require(actions.removeFromServer == [Self.form], "the precondition: the feed is dropped")
            var sent: [String] = []
            let said = await GPodderSync().applyConflictResolution(actions, snapshot: snapshot, rest: .runs) { _, remove in sent = remove }
            #expect(said == nil)
            #expect(Set(sent) == [shown, spelled], "sent: \(sent)")
        }
    }

    @Test("what is kept of a podcast that was left to tell it from another names no address: the access in it stands there no second time")
    func theNoteCarriesNoAccess() async throws {
        let secret = "Word-93x", feed = "https://both.example/feed.xml?pid=1&token=\(secret)"
        try await device(following: [feed]) { subs in
            try leave(feed, subs)
            let data = try #require(AppStorageKeys.store.data(forKey: AppStorageKeys.gpodderUnsubscribes))
            let rows = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
            try #require(rows.count == 1)
            let beside = rows[0].filter { $0.key != "feed" }
            #expect(beside.keys.contains("places"), "nothing tells it from another podcast of the same form")
            #expect(!"\(beside)".lowercased().contains(secret.lowercased()) && !"\(beside)".contains("both.example"), "\(beside.keys.sorted())")
        }
    }

    /// The fields an earlier build reads and writes.
    private struct EarlierNote: Codable {
        let feed: String
        var account: AccountStamp?
        var leftOffMs: Double?
    }

    @Test("a removal reads in both builds: this one reads the earlier form, an earlier one reads this form")
    func bothBuildsRead() async throws {
        let store = AppStorageKeys.store
        store.set(Data(#"[{"feed":"both.example/feed.xml"}]"#.utf8), forKey: AppStorageKeys.gpodderUnsubscribes)
        #expect(GPodderUnsubscribe.waiting(in: store).map(\.feed) == ["both.example/feed.xml"])
        store.removeObject(forKey: AppStorageKeys.gpodderUnsubscribes)
        try await device(following: [Self.one]) { subs in
            try leave(Self.one, subs)
            let data = try #require(store.data(forKey: AppStorageKeys.gpodderUnsubscribes))
            #expect(try JSONDecoder().decode([EarlierNote].self, from: data).map(\.feed) == [Self.form])
        }
    }
}
#endif
