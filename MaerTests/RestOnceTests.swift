// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The rest of the review: work done twice, a rule written twice, a range
/// that can stop the app, an age said wrongly, an order left to chance.
struct RestOnceTests {
    private static func text(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent(path)))
    }

    private static func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    // MARK: the union of a list

    @Test("the union of two versions of a list keeps the newer side's order, the older side's own entries after it")
    func theUnionKeepsItsOrder() {
        var newer = MaerPlaylistMerge.Entry(name: "l", updatedAt: 200, itemIds: ["a", "b", "c"])
        newer.added = ["a": 1, "b": 1, "c": 1]
        var older = MaerPlaylistMerge.Entry(name: "l", updatedAt: 100, itemIds: ["c", "d", "a", "e"])
        older.added = ["c": 1, "d": 1, "a": 1, "e": 1]
        #expect(MaerPlaylistMerge.unite(older, newer, list: "l").itemIds == ["a", "b", "c", "d", "e"])
    }

    @Test("an entry stands once in the union, however often either side lists it")
    func anEntryStandsOnceInTheUnion() {
        let newer = MaerPlaylistMerge.Entry(name: "l", updatedAt: 200, itemIds: ["a", "b", "a"])
        let older = MaerPlaylistMerge.Entry(name: "l", updatedAt: 100, itemIds: ["c", "b", "c", "a"])
        #expect(MaerPlaylistMerge.unite(newer, older, list: "l").itemIds == ["a", "b", "c"])
    }

    // MARK: the days of the statistics

    @Test("the last days of the statistics: oldest first, none for zero or a negative count")
    func theDaysHaveABound() {
        #expect(ListeningStatsStore.dayOffsets(lastDays: 3) == [2, 1, 0]
                && ListeningStatsStore.dayOffsets(lastDays: 0).isEmpty
                && ListeningStatsStore.dayOffsets(lastDays: -2).isEmpty)
    }

    // MARK: the patterns of a part number

    @Test("the four patterns of a part number all build, and they are built once: every title asks the same ones")
    func thePatternsOnce() throws {
        let first = PodcastWorkOrder.numberPatterns.map(\.regex)
        try #require(first.count == 4, "a pattern did not build and was left out")
        let titles = ["A (1/8)", "A 2/8", "A Teil 3 von 8", "A Folge 4"]
        #expect(titles.map { PodcastWorkOrder.part(fromTitle: $0)?.index } == [1, 2, 3, 4])
        let again = PodcastWorkOrder.numberPatterns.map(\.regex)
        #expect(zip(first, again).allSatisfy { $0 === $1 }, "the patterns are built again for every title")
    }

    // MARK: the age of a logo

    @Test("the age of a logo: minutes below an hour, hours below a day, then days")
    func theAgeInWords() {
        // Minutes and hours in the one form of a duration, which only its
        // rule writes.
        #expect(RadioLogoReport.ageText(seconds: 300) == "gerade eben"
                && RadioLogoReport.ageText(seconds: 1_200) == "vor " + DurationText.length(minutes: 20)
                && RadioLogoReport.ageText(seconds: 7_200) == "vor " + DurationText.length(minutes: 120)
                && RadioLogoReport.ageText(seconds: 172_800) == "vor 2 Tagen")
    }

    // MARK: the order of undated entries

    @Test("undated entries of the same source position stand in a fixed order of their kinds")
    func theKindsHaveAnOrder() {
        let kinds: [RecentlyPlayedRow.Entry] = [.album(id: "a"), .station(id: "s"), .catalogTrack(id: "c"), .ownList(id: "o")]
        #expect(kinds.map(\.kindRank) == [0, 1, 2, 3])
    }

    // MARK: the grid of books

    @Test("the grid of books: as many columns of 108 pt as fit with 16 pt between and beside them, never none, the cells sharing the rest",
          arguments: [(0, 3, 132), (100, 1, 68), (263, 1, 231), (264, 2, 108), (402, 3, 338.0 / 3),
                      (1_024, 8, 110)] as [(CGFloat, Int, CGFloat)])
    func theGrid(width: CGFloat, columns: Int, cell: CGFloat) {
        #expect(BookGridMetrics.columnCount(width: width) == columns)
        #expect(abs(BookGridMetrics.cellWidth(width: width) - cell) < 0.001)
    }

    // MARK: attributes and doc comments

    // MARK: the shortcuts

    @Test("a query hands back what the ids name, in the order of the ids; an unknown id is left out, the first of two with one id answers")
    func theEntitiesOnce() {
        let items = [("a", 1), ("b", 2), ("a", 3), ("c", 4)]
        let picked = EntityPick.picked(["c", "gone", "a", "b"], from: items, id: { $0.0 })
        #expect(picked.map(\.1) == [4, 1, 2])
        #expect(EntityPick.picked([], from: items, id: { $0.0 }).isEmpty)
    }

    @Test("a suggestion of any kind is the first twelve entries, in their order")
    func theSuggestionsOnce() {
        #expect(BookQuery.suggested(in: Array(1...20)) == Array(1...12))
        #expect(BookQuery.suggested(in: ["a", "b"]) == ["a", "b"])
    }

    @Test("a show offers and starts its newest episode first, whatever order the show holds them in")
    func theNewestFirstOnce() {
        func episode(_ name: String, _ published: Double) -> PodcastEpisode {
            PodcastEpisode(guid: "rss:feed:\(name)", title: name, audioURL: "https://example.org/\(name).mp3",
                           pubDate: published, duration: 60)
        }
        let show = PodcastShow(id: "feed:show", title: "Show", author: nil, artworkURL: nil, description: nil,
                               feedURL: "https://example.org/feed",
                               episodes: [episode("middle", 2_000), episode("old", 1_000), episode("new", 3_000)])
        #expect(EpisodeOffer.offeredNewestFirst(show).map(\.title) == ["new", "middle", "old"])
        #expect(EpisodeOffer.episodes(from: [show]).map(\.title) == ["new", "middle", "old"])
        #expect(EpisodeOffer.showStart(show, state: { _ in .unplayed }) == "rss:feed:new")
    }

    // MARK: the routing of the session

    @Test("the session hands every namespace to the provider of its source, a catalogue's by the list of the catalogues")
    @MainActor
    func theSessionAsksTheNamespace() {
        let session = AppSession.shared
        #expect(session.provider(for: "local:a") is LocalProvider)
        #expect(session.provider(for: "abspod:a:b") is ABSPodcastProvider)
        #expect(session.provider(for: "rss:a:b") is RSSProvider)
        #expect(session.provider(for: "sub:a") is SubsonicProvider)
        #expect(session.provider(for: "jf:a") is JellyfinProvider)
        #expect(session.provider(for: "radio:a") is RadioProvider)
        for prefix in FreeCatalog.allPrefixes {
            #expect(session.provider(for: prefix + "a") is FreeCatalogProvider, "\(prefix) reaches another source")
        }
        #expect(session.provider(for: "other:a") is UnknownSourceProvider)
        #expect(session.provider(for: "li_a").providerId == session.provider.providerId, "an id without a namespace is the library's")
    }

    // MARK: the conflict page

    @Test("a gpodder conflict names a feed by the first subscribed show of that feed")
    func theFirstShowNamesTheFeed() {
        let one = PodcastShow(id: "a", title: "One", author: nil, artworkURL: nil, description: nil,
                              feedURL: "https://example.org/feed", episodes: [])
        let two = PodcastShow(id: "b", title: "Two", author: nil, artworkURL: nil, description: nil,
                              feedURL: "https://example.org/feed", episodes: [])
        let feed = PodcastIdentity.normalizeFeedURL("https://example.org/feed")
        #expect(GPodderConflictResolutionView.titlesByFeed([one, two])[feed] == "One")
    }
}
#endif
