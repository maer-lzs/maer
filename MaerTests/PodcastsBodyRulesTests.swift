// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// What the bodies of the mounted tabs read per show is taken once, outside
/// of drawing, with the answer the bodies gave (measured on the simulator:
/// the podcast tab's body was the largest part of every tab switch).
struct PodcastsBodyRulesTests {
    static func show(_ url: String, origin: String? = nil) -> PodcastShow {
        var show = PodcastShow(id: "feed:\(url)", title: url, author: nil, artworkURL: nil, description: nil,
                               feedURL: url,
                               episodes: [PodcastEpisode(guid: "rss:\(url):1", title: "1", audioURL: "\(url)/1.mp3",
                                                         pubDate: 1000, duration: 600)])
        show.origin = origin
        return show
    }

    static func info(_ url: String) -> RecentShowInfo {
        RecentShowInfo(show: show(url), lastUpdated: 1, newCount: 0)
    }

    @Test("an info's feed key is the feed key of its address, taken once")
    func theInfoCarriesItsFeedKey() {
        for url in ["https://Feeds.Example.org/Show.xml", "http://feeds.example.org/show.xml/",
                    "https://feeds.example.org/show.xml"] {
            #expect(Self.info(url).feedKey == PodcastIdentity.feedKey(url), "\(url)")
        }
    }

    /// The rules as the body wrote them, with the key taken from the address.
    static func looseBefore(_ infos: [RecentShowInfo], lists: [[String]]) -> [String] {
        let kept = Set(PodcastFolder.loose(infos.map { PodcastIdentity.feedKey($0.show.feedURL) },
                                           folded: PodcastFolder.foldedShows(in: lists)))
        return infos.filter { kept.contains(PodcastIdentity.feedKey($0.show.feedURL)) }.map(\.id)
    }

    static func inFolderBefore(_ infos: [RecentShowInfo], entries: [String]) -> [String] {
        let byKey = Dictionary(infos.map { (PodcastIdentity.feedKey($0.show.feedURL), $0) },
                               uniquingKeysWith: { first, _ in first })
        return entries.compactMap(PodcastFolder.feedKey(of:)).compactMap { byKey[$0] }.map(\.id)
    }

    @Test("the loose grid and a folder give the shows and order the body gave")
    func looseAndFolderAsBefore() {
        let urls = ["https://A.example.org/a.xml", "https://b.example.org/b.xml", "http://c.example.org/c.xml/",
                    "https://d.example.org/d.xml", "https://e.example.org/e.xml"]
        let infos = urls.map(Self.info)
        let folderOne = [PodcastFolder.entry(feedKey: PodcastIdentity.feedKey(urls[3])),
                         PodcastFolder.entry(feedKey: PodcastIdentity.feedKey(urls[0]))]
        let folderTwo = [PodcastFolder.entry(feedKey: PodcastIdentity.feedKey(urls[2]))]
        let lists = [folderOne, folderTwo, ["rss:x:1"]]
        #expect(RecentShowInfo.loose(infos, lists: lists).map(\.id) == Self.looseBefore(infos, lists: lists))
        #expect(RecentShowInfo.loose(infos, lists: lists).count == 2, "the precondition: three shows are folded")
        #expect(RecentShowInfo.inFolder(infos, entries: folderOne).map(\.id) == Self.inFolderBefore(infos, entries: folderOne))
        #expect(RecentShowInfo.inFolder(infos, entries: folderOne).count == 2)
    }

    @Test("the paid shows are the shows the lock index calls paid, each cause")
    func thePaidShows() {
        let urls = ["https://signed.example.org/s.xml", "https://free.example.org/f.xml",
                    "https://blocked.example.org/b.xml", "https://manual.example.org/m.xml",
                    "https://mirror.example.org/x.xml"]
        var index = FeedLockIndex()
        index.signedIn = [PodcastIdentity.feedKey(urls[0]), PodcastIdentity.feedKey(urls[4])]
        index.blocked = [PodcastIdentity.feedKey(urls[2])]
        index.manual = [PodcastIdentity.feedKey(urls[3])]
        index.mirrored = [PodcastIdentity.feedKey(urls[4])]
        let shows = urls.map { Self.show($0) }
        let expected = shows.filter { index.isPremium(feedURL: $0.feedURL) }.map(\.id)
        #expect(PremiumShows.pick(shows, index: index).map(\.id) == expected)
        #expect(!expected.isEmpty, "the precondition: some show is paid")
    }

    @Test("the kept guids of the mirrored shows are what the store's question gave")
    func theMirroredGuids() {
        let shows = [Self.show("https://m.example.org/m.xml", origin: "pinchflat"),
                     Self.show("https://p.example.org/p.xml")]
        let before = Set(shows.filter { $0.origin != nil }.flatMap { $0.episodes.map(\.guid) })
        #expect(PodcastSubscriptions.mirroredGuids(shows) == before)
        #expect(before.count == 1, "the precondition")
    }

    @Test("the store's answer to the mirrored episodes follows a show into the mirrored group and out of it", .ownStores)
    @MainActor
    func theStoreKeepsTheMirroredGuids() async throws {
        try await OwnPodcastStore.run { subs in
            let feed = "https://mirror.example/one.xml"
            let show = OwnPodcastStore.show(feed)
            subs._testFeedFetcher = { _ in .show(show) }
            #expect(subs.mirroredEpisodeGuids().isEmpty)
            let answer = await subs.subscribeUnlessOnServer(urlString: feed, notesCloud: false, isSingleUserAct: false,
                                                            mirror: .init(origin: "pinchflat:mirror.example") { true })
            try #require(answer == .subscribed)
            #expect(subs.mirroredEpisodeGuids() == Set(show.episodes.map(\.guid)))
            subs.removeMirrored(feedURL: feed)
            #expect(subs.mirroredEpisodeGuids().isEmpty)
        }
    }

    @Test("Start's Discover token changes with an owned show and not with its order")
    func theDiscoverToken() {
        let base = HomeDiscoverToken.make(recommendationsEnabled: true, contentVersion: 3, ownedFeeds: ["a", "b"])
        #expect(HomeDiscoverToken.make(recommendationsEnabled: true, contentVersion: 3, ownedFeeds: ["a", "b", "c"]) != base)
        #expect(HomeDiscoverToken.make(recommendationsEnabled: true, contentVersion: 3, ownedFeeds: ["b", "a"]) == base)
    }

    static func source(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent(path),
                                                   encoding: .utf8))
    }

}
#endif
