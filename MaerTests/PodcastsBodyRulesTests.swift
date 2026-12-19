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

    /// The members of `PodcastsView` the body reads: everything between the
    /// struct and its task, except the task's helpers named here.
    @Test("the podcast tab's body normalises no address and merges no sources", .needsTheSources)
    func thePodcastBodyDoesNoPerShowWork() throws {
        let text = try Self.source("Sources/Views/PodcastsView.swift")
        let start = try #require(text.range(of: "struct PodcastsView: View {"))
        let end = try #require(text.range(of: "final class PodcastsRecomputeScope"))
        var view = String(text[start.upperBound..<end.lowerBound])
        for helper in ["private func computeSections() async -> PodcastSectionsResult {"] {
            if let body = functionBody(of: helper, in: view) { view = view.replacingOccurrences(of: body, with: "") }
        }
        #expect(!view.contains("PodcastIdentity.feedKey("), "a key taken per show in drawing")
        #expect(!view.contains("normalizeFeedURL("))
        #expect(!view.contains("allShows.isEmpty"), "the body merges all sources to ask whether there are any")
        #expect(!view.contains("allShows.filter"), "the paid shows taken per drawing")
        #expect(view.contains("PremiumShows.pick("), "the paid shows come from the task")
        #expect(view.contains("PodcastsTabKeys.taskExtra(isActive: isActive"), "the task's key")
        #expect(view.contains("TabRecomputeGate.shouldCompute("), "the gate")
        let info = try #require(text.range(of: "nonisolated struct RecentShowInfo"))
        let infoText = String(text[info.upperBound..<start.lowerBound])
        #expect(infoText.components(separatedBy: "PodcastIdentity.feedKey(").count == 2, "the key once, in init")
    }

    @Test("the grid of new episodes takes its sets from its owner", .needsTheSources)
    func theGridTakesItsSets() throws {
        let text = try Self.source("Sources/Views/Podcasts/LatestEpisodesGrid.swift")
        #expect(!text.contains("CoListenedShows.current()"), "the heard list read and normalised per drawing")
        #expect(!text.contains("mirroredEpisodeGuids()"), "every mirrored episode gathered per drawing")
        let store = try Self.source("Sources/Providers/PodcastSubscriptions.swift")
        let caches = try #require(functionBody(of: "private func rebuildCaches() {", in: store))
        #expect(caches.contains("mirroredGuidSet = Self.mirroredGuids(shows)"))
    }

    @Test("Start's Discover token and the radio task ask their rule", .needsTheSources)
    func startAndRadioAskTheirRule() throws {
        let home = try Self.source("Sources/Views/HomeView.swift")
        let token = try #require(functionBody(of: "private var discoverToken: String {", in: home))
        #expect(!token.contains("ownedFeedKeys("), "the own feeds normalised per drawing")
        #expect(token.contains("HomeDiscoverToken.make("))
        let radio = try Self.source("Sources/Views/Radio/RadioView.swift")
        #expect(radio.contains(".task(id: RadioTabKeys.taskKey(isActive: isActive"))
        #expect(radio.contains("TabRecomputeGate.shouldCompute("))
    }
}
#endif
