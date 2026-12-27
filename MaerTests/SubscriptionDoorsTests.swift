// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What a subscription leaves behind when it comes and when it goes: the
/// answer of the door and the marks of the feed.
@MainActor
@Suite(.ownStores, .timeLimit(.minutes(1)))
struct SubscriptionDoorsTests {
    private static let paid = "https://doors.example/feed?token=secret"
    private static let free = "https://doors.example/free.xml"

    private func answersEverything(_ url: URL) -> FeedFetchOutcome { .show(OwnSubscriptions.show(url, title: "One Show")) }

    @Test("the free twin of a held paid show is not told as subscribed, and nothing waits for it")
    func aFreeTwinIsNotSubscribed() async throws {
        let (subs, defaults, close) = try await OwnSubscriptions.storeAndDefaults()
        defer { close() }
        subs._testFeedFetcher = { answersEverything($0) }
        try #require(await subs.subscribe(urlString: Self.paid, notesCloud: false))
        let key = PodcastIdentity.feedKey(Self.free)
        subs._testFeedFetcher = { _ in .status(404) }
        await subs.adoptCloudSubscriptions(added: [(feedURL: Self.free, t: 1)], removed: []).value
        try #require(subs.feedsNotFollowed[key] != nil, "the precondition: the feed waits")

        subs._testFeedFetcher = { answersEverything($0) }
        let answer = await subs.subscribeUnlessOnServer(urlString: Self.free)
        #expect(answer == .keptApart(title: "One Show"), "\(answer)")
        #expect(subs.shows.map(\.feedURL) == [Self.paid], "the precondition: nothing was subscribed")
        #expect(subs.feedsNotFollowed.isEmpty && FeedAdoptionPending.pending(defaults: defaults).isEmpty,
                "the feed the paid show stands for still waits")
    }

    /// The ways a feed that waits is settled without its own retry.
    nonisolated enum Way: CaseIterable, Sendable { case followed, unsubscribedElsewhere }

    @Test("a feed not followed yet waits no longer once it is followed on another way, or left on another device", arguments: Way.allCases)
    func theMarkGoes(way: Way) async throws {
        let (subs, defaults, close) = try await OwnSubscriptions.storeAndDefaults()
        defer { close() }
        let key = PodcastIdentity.feedKey(Self.free)
        subs._testFeedFetcher = { _ in .status(404) }
        await subs.adoptCloudSubscriptions(added: [(feedURL: Self.free, t: 1)], removed: []).value
        try #require(subs.feedsNotFollowed[key] != nil, "the precondition: the feed waits")
        subs._testFeedFetcher = { answersEverything($0) }
        switch way {
        case .followed: #expect(await subs.subscribe(urlString: Self.free, notesCloud: false))
        case .unsubscribedElsewhere: await subs.adoptCloudSubscriptions(added: [], removed: [key]).value
        }
        #expect(subs.feedsNotFollowed.isEmpty && FeedAdoptionPending.pending(defaults: defaults).isEmpty)
    }

    @Test("an unsubscribe made on another device takes the refusal of the feed along, like one made here", arguments: [true, false])
    func theRefusalGoes(elsewhere: Bool) async throws {
        let (subs, defaults, close) = try await OwnSubscriptions.storeAndDefaults()
        defer { close() }
        try OwnPodcastStore.openRSS()
        subs._testFeedFetcher = { answersEverything($0) }
        try #require(await subs.subscribe(urlString: Self.paid, notesCloud: false))
        let show = try #require(subs.shows.first)
        var now = 1_000_000.0
        subs.clock = { now }
        subs._testFeedFetcher = { _ in .status(403) }
        for _ in 0..<3 { await subs.refreshAll(); now += 43_200 }
        try #require(subs.isAccessRefused(show), "the precondition: the refusal lasts")
        if elsewhere {
            await subs.adoptCloudSubscriptions(added: [], removed: [PodcastIdentity.feedKey(Self.paid)]).value
        } else {
            subs.unsubscribe(id: show.id, notesCloud: false)
        }
        #expect(subs.shows.isEmpty)
        #expect(!subs.isAccessRefused(show) && FeedRefusal.lasting(defaults: defaults).isEmpty)
    }

    @Test("a new link that fails says why, and the feed waits again")
    func aFailedNewLinkSaysSo() async throws {
        let (subs, close) = try await OwnSubscriptions.store()
        defer { close() }
        let key = PodcastIdentity.feedKey(Self.free)
        subs._testFeedFetcher = { _ in .status(403) }
        await subs.adoptCloudSubscriptions(added: [(feedURL: Self.free, t: 1)], removed: []).value
        let run = try #require(subs.replaceAdoption(feedKey: key, newURL: "https://doors.example/new.xml"), "a marked feed takes no new link")
        #expect(await run.value == .failed(sentence: String(localized: "This podcast could not be loaded. Try again later.")))
        #expect(subs.feedsNotFollowed[key] != nil, "the old feed waits no more")
        #expect(subs.replaceAdoption(feedKey: "unknown", newURL: Self.free) == nil)
    }

    @Test("a feed left on another device while its adoption runs does not come in, the others do", arguments: [1, 2])
    func aFeedLeftMeanwhileStaysAway(left: Int) async throws {
        let (subs, close) = try await OwnSubscriptions.store()
        defer { close() }
        let offered = (1...3).map { "https://doors.example/\($0).xml" }
        var asked = 0
        subs._testFeedFetcher = { url in
            asked += 1
            // While the first is on its way: itself, or the one behind it.
            if asked == 1 {
                await subs.adoptCloudSubscriptions(added: [], removed: [PodcastIdentity.feedKey(offered[left - 1])]).value
            }
            return answersEverything(url)
        }
        await subs.adoptCloudSubscriptions(added: offered.enumerated().map { (feedURL: $1, t: Double($0)) }, removed: []).value
        #expect(Set(subs.shows.map(\.feedURL)) == Set(offered).subtracting([offered[left - 1]]))
        #expect(subs.feedsNotFollowed.isEmpty)
    }


    @Test("a stored address of a paid feed that left goes at the next start")
    func noPaidAddressLiesInTheSettings() throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let defaults = AppStorageKeys.store
        let aside = CorruptStore.asideKey(AppStorageKeys.podcastPaidTwin)
        for key in [AppStorageKeys.podcastPaidTwin, aside] { defaults.set(["feed:free": Self.paid], forKey: key) }
        _ = PodcastSubscriptions(fileURL: folder.file("podcast_subscriptions.json"), database: folder.database(),
                                 defaults: defaults, isTheApp: false)
        #expect(defaults.object(forKey: AppStorageKeys.podcastPaidTwin) == nil)
        #expect(defaults.object(forKey: aside) == nil, "the copy set aside keeps the address")
    }
}
#endif
