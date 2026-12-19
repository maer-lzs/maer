// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The feed of an episode comes from a table, with the answer the search
/// over every episode of every show gave (measured on a device: that search
/// was most of the 846 ms of a switch to Start).
struct EpisodeFeedLookupTests {
    static func show(_ name: String, episodes: [String]) -> PodcastShow {
        let url = "https://feeds.example.org/\(name).xml"
        return PodcastShow(id: "feed:\(name)", title: name, author: nil, artworkURL: nil,
                           description: nil, feedURL: url,
                           episodes: episodes.map {
                               PodcastEpisode(guid: $0, title: $0, audioURL: "https://feeds.example.org/\($0).mp3",
                                              pubDate: 1000, duration: 600)
                           })
    }

    /// The rule the table replaces, as `feedURL(forEpisodeId:)` wrote it.
    static func searched(_ id: String, shows: [PodcastShow], session: [String: String],
                         listened: [String: String]) -> String? {
        shows.first { $0.episodes.contains { $0.guid == id } }?.feedURL ?? session[id] ?? listened[id]
    }

    static func lookup(_ shows: [PodcastShow], session: [String: String] = [:],
                       listened: [String: String] = [:]) -> EpisodeFeedLookup {
        EpisodeFeedLookup(subscribed: EpisodeFeedLookup.index(shows),
                          session: { session[$0] }, listened: { listened[$0] })
    }

    @Test("an episode in two shows gives the feed of the first, as the search did")
    func anEpisodeInTwoShowsGivesTheFirst() {
        let shows = [Self.show("first", episodes: ["rss:k:twice"]), Self.show("second", episodes: ["rss:k:twice"])]
        #expect(Self.lookup(shows).feed(of: "rss:k:twice") == "https://feeds.example.org/first.xml")
    }

    @Test("the subscriptions before the browsed half before the heard half, each alone, none is nil")
    func theThreePlaces() {
        let shows = [Self.show("sub", episodes: ["rss:s:1", "rss:s:all"]),
                     Self.show("sub2", episodes: ["rss:s:all"])]
        let session = ["rss:b:1": "https://browsed.example.org/b.xml", "rss:s:all": "https://browsed.example.org/s.xml",
                       "rss:b:both": "https://browsed.example.org/both.xml"]
        let listened = ["rss:h:1": "https://heard.example.org/h.xml", "rss:s:all": "https://heard.example.org/s.xml",
                        "rss:b:both": "https://heard.example.org/both.xml"]
        let lookup = Self.lookup(shows, session: session, listened: listened)
        #expect(lookup.feed(of: "rss:s:1") == "https://feeds.example.org/sub.xml", "subscribed alone")
        #expect(lookup.feed(of: "rss:b:1") == "https://browsed.example.org/b.xml", "browsed alone")
        #expect(lookup.feed(of: "rss:h:1") == "https://heard.example.org/h.xml", "heard alone")
        #expect(lookup.feed(of: "rss:b:both") == "https://browsed.example.org/both.xml", "browsed before heard")
        #expect(lookup.feed(of: "rss:none") == nil)
        for id in ["rss:s:1", "rss:s:all", "rss:b:1", "rss:h:1", "rss:b:both", "rss:none"] {
            #expect(lookup.feed(of: id) == Self.searched(id, shows: shows, session: session, listened: listened),
                    "the same answer as the search for \(id)")
        }
    }

    static func source(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent(path),
                                                   encoding: .utf8))
    }

    @Test("the store answers from the table, built with the rule, never by a search", .needsTheSources)
    func theStoreReadsTheTable() throws {
        let text = try Self.source("Sources/Providers/PodcastSubscriptions.swift")
        let body = try #require(functionBody(of: "func feedURL(forEpisodeId episodeId: String) -> String? {", in: text))
        #expect(!body.contains(".first {") && !body.contains("episodes.contains"), "the search is back")
        #expect(body.contains("feedLookup("), "the nine callers read the table through here")
        let lookup = try #require(functionBody(of: "private func feedLookup(readsHeardOnce: Bool) -> EpisodeFeedLookup {",
                                               in: text))
        #expect(lookup.contains("subscribed: feedIndex"), "the lookup answers from the table")
        #expect(!lookup.contains(".first {") && !lookup.contains("episodes.contains"), "the search is back")
        let caches = try #require(functionBody(of: "private func rebuildCaches() {", in: text))
        #expect(caches.contains("feedIndex = EpisodeFeedLookup.index(shows)"))
    }

    @Test("Start's browsed episodes read the own feeds and the table once per run", .needsTheSources)
    func theRowsReadOncePerRun() throws {
        let text = try Self.source("Sources/ViewModels/SharedRows.swift")
        let body = try #require(functionBody(of: "static func browsedEpisodes() -> [LibraryItem] {", in: text))
        #expect(body.components(separatedBy: "ownedFeedKeys()").count == 2, "the own feeds once per run")
        #expect(body.components(separatedBy: "episodeFeeds()").count == 2, "the table once per run")
        #expect(body.contains("episodeIsFollowed($0, feeds: feeds, owned: owned)"))
    }

    @Test("Start's task carries the gate's key and asks the gate", .needsTheSources)
    func startAsksTheGate() throws {
        let text = try Self.source("Sources/Views/HomeView.swift")
        #expect(text.contains(".task(id: HomeRecomputeGate.taskKey(isActive: isActive, content: recomputeToken))"))
        #expect(text.contains("HomeRecomputeGate.shouldCompute("))
        let token = try #require(functionBody(of: "private var recomputeToken: String {", in: text))
        #expect(!token.contains("isActive"), "the content token carries the tab again")
    }
}
#endif
