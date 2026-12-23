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

    @Test("the store names the feed of an episode as soon as its show is followed, and no longer once it is not")
    @MainActor
    func theStoreKeepsItsTable() async throws {
        let (subs, close) = try await OwnSubscriptions.store()
        defer { close() }
        let addresses = ["https://first.example/feed.xml", "https://second.example/feed.xml"]
        subs._testFeedFetcher = { url in
            var show = OwnSubscriptions.show(url, title: url.host ?? "-")
            show.episodes[0].guid = "rss:table:\(url.host ?? "-")"
            show.episodes[1].guid = "rss:table:both"
            return .show(show)
        }
        for address in addresses { try #require(await subs.subscribe(urlString: address, notesCloud: false)) }
        #expect(subs.feedURL(forEpisodeId: "rss:table:first.example") == addresses[0])
        #expect(subs.feedURL(forEpisodeId: "rss:table:second.example") == addresses[1])
        let first = try #require(subs.shows.first)
        #expect(subs.feedURL(forEpisodeId: "rss:table:both") == first.feedURL, "an episode in two shows belongs to the first")
        subs.unsubscribe(id: first.id, notesCloud: false)
        let left = try #require(subs.shows.first)
        #expect(subs.feedURL(forEpisodeId: "rss:table:both") == left.feedURL, "the table still names a show that left")
    }

    @Test("a started episode counts as followed by its feed among the own ones; one without a feed counts as followed")
    @MainActor
    func aStartedEpisodeIsJudgedByItsFeed() {
        let feeds = Self.lookup([Self.show("own", episodes: ["rss:o:1"])],
                                session: ["rss:b:1": "https://browsed.example.org/b.xml"])
        let owned: Set = [PodcastIdentity.normalizeFeedURL("https://feeds.example.org/own.xml")]
        #expect(SharedRows.episodeIsFollowed("rss:o:1", feeds: feeds, owned: owned))
        #expect(!SharedRows.episodeIsFollowed("rss:b:1", feeds: feeds, owned: owned), "a browsed episode falls out of Continue")
        #expect(SharedRows.episodeIsFollowed("rss:none", feeds: feeds, owned: owned))
    }
}
#endif
