// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The co-listened rule is pure: kept browsed episodes joined with the
/// listen log, minus subscriptions and the hidden list, inside a window,
/// capped. Every decision of the order has a witness here.
struct CoListenedTests {
    static let day: Double = 24 * 3600 * 1000
    static let now: Double = 1_800_000_000_000

    static func row(_ feed: String, playedAt: Double, played: Bool = true, observed: Bool = true,
                    title: String = "Show") -> CoListened.Listened {
        CoListened.Listened(feedKey: feed, feedURL: "https://" + feed + "/feed", showTitle: title,
                            playedAt: playedAt, isPlayed: played, hasObservedTime: observed)
    }

    @Test("A fully listened episode in the window makes the show co-listened")
    func oneObservedPlayThroughInsideTheWindow() {
        let shows = CoListened.evaluate(listened: [Self.row("a", playedAt: Self.now - 2 * Self.day)],
                                     subscribedFeedKeys: [], hiddenFeedKeys: [], now: Self.now).shows
        #expect(shows.map(\.feedKey) == ["a"])
        #expect(shows.first?.feedURL == "https://a/feed")
    }

    @Test("After sixty days without another episode the show drops out by itself")
    func leavesAfterTheWindow() {
        let inside = Self.row("a", playedAt: Self.now - 59 * Self.day)
        let outside = Self.row("b", playedAt: Self.now - 61 * Self.day)
        let shows = CoListened.evaluate(listened: [inside, outside],
                                     subscribedFeedKeys: [], hiddenFeedKeys: [], now: Self.now).shows
        #expect(shows.map(\.feedKey) == ["a"])
        #expect(CoListened.windowDays == 60)
    }

    @Test("The count names why a row fell: not observed, window, subscribed, hidden")
    func tallyNamesEveryDrop() {
        let rows = [Self.row("kept", playedAt: Self.now - Self.day),
                    Self.row("old", playedAt: Self.now - 61 * Self.day),
                    Self.row("book", playedAt: Self.now - Self.day, observed: false),
                    Self.row("sub", playedAt: Self.now - Self.day),
                    Self.row("hid", playedAt: Self.now - Self.day),
                    Self.row("", playedAt: Self.now)]
        let (shows, tally) = CoListened.evaluate(listened: rows, subscribedFeedKeys: ["sub"],
                                                 hiddenFeedKeys: ["hid"], now: Self.now)
        #expect(shows.map(\.feedKey) == ["kept"])
        #expect(tally == CoListened.Tally(listened: 6, shows: 1, unobservedDropped: 2, windowDropped: 1,
                                          subscribedDropped: 1, hiddenDropped: 1))
    }

    @Test("Time booked afterwards does not count, nor does a tombstone")
    func bookkeepingAndTombstonesDoNotCount() {
        let synthesized = Self.row("a", playedAt: Self.now - Self.day, observed: false)
        let unplayed = Self.row("b", playedAt: Self.now - Self.day, played: false)
        let shows = CoListened.evaluate(listened: [synthesized, unplayed],
                                     subscribedFeedKeys: [], hiddenFeedKeys: [], now: Self.now).shows
        #expect(shows.isEmpty)
    }

    @Test("Subscribed or hidden is never co-listened")
    func subscribedAndHiddenAreOut() {
        let rows = [Self.row("subscribed", playedAt: Self.now - Self.day),
                    Self.row("hidden", playedAt: Self.now - Self.day),
                    Self.row("free", playedAt: Self.now - Self.day)]
        let shows = CoListened.evaluate(listened: rows, subscribedFeedKeys: ["subscribed"],
                                     hiddenFeedKeys: ["hidden"], now: Self.now).shows
        #expect(shows.map(\.feedKey) == ["free"])
    }

    @Test("No cap: all shows in the window, the most recently listened first, per show the latest full listen")
    func noCapAndOrder() {
        var rows: [CoListened.Listened] = []
        for i in 0..<12 {
            rows.append(Self.row("s\(i)", playedAt: Self.now - Double(i) * Self.day))
            rows.append(Self.row("s\(i)", playedAt: Self.now - Double(i + 20) * Self.day))
        }
        let shows = CoListened.evaluate(listened: rows.shuffled(),
                                     subscribedFeedKeys: [], hiddenFeedKeys: [], now: Self.now).shows
        #expect(shows.count == 12, "the old cap of ten fell; the window is the only limit")
        #expect(shows.map(\.feedKey) == (0..<12).map { "s\($0)" })
        #expect(shows.first?.lastPlayedAt == Self.now)
    }

    @Test("The show counts its listened episodes, regardless of order")
    func showCountsItsPlayedEpisodes() {
        let rows = [Self.row("a", playedAt: Self.now - Self.day),
                    Self.row("a", playedAt: Self.now),
                    Self.row("a", playedAt: Self.now - 2 * Self.day),
                    Self.row("b", playedAt: Self.now)]
        let shows = CoListened.evaluate(listened: rows, subscribedFeedKeys: [],
                                     hiddenFeedKeys: [], now: Self.now).shows
        let a = shows.first { $0.feedKey == "a" }
        #expect(a?.playedEpisodes == 3)
        // The latest entry stays the one that sets the other fields.
        #expect(a?.lastPlayedAt == Self.now)
        #expect(shows.first { $0.feedKey == "b" }?.playedEpisodes == 1)
    }

    @Test("One episode is a glance, two are taste")
    func oneEpisodeDoesNotCountForTaste() {
        let one = CoListened.evaluate(listened: [Self.row("a", playedAt: Self.now)],
                                   subscribedFeedKeys: [], hiddenFeedKeys: [], now: Self.now).shows
        #expect(one.first.map(CoListened.countsForTaste) == false)
        // The ROW carries it anyway: there the question is a different one.
        #expect(one.count == 1)
        let two = CoListened.evaluate(listened: [Self.row("a", playedAt: Self.now),
                                              Self.row("a", playedAt: Self.now - Self.day)],
                                   subscribedFeedKeys: [], hiddenFeedKeys: [], now: Self.now).shows
        #expect(two.first.map(CoListened.countsForTaste) == true)
    }

    @Test("A hidden co-listened show does not count in taste either")
    func hiddenShowNeverCountsForTaste() {
        let shows = CoListened.evaluate(listened: [Self.row("a", playedAt: Self.now),
                                                Self.row("a", playedAt: Self.now - Self.day)],
                                     subscribedFeedKeys: [], hiddenFeedKeys: ["a"], now: Self.now).shows
        #expect(shows.isEmpty, "ausgeblendet faellt vor der Zaehlung")
    }

    @Test("A subscription weighs twice as much as a co-listened show of the same listening time")
    func subscriptionWeighsTwiceTheCoListened() {
        typealias Taste = PodcastRecommendationsStore.TasteShow
        let listening = ["own": 100.0, "heard": 100.0]
        let shows = [Taste(id: "own", author: "Verlag A", categories: ["History"], share: 1),
                     Taste(id: "heard", author: "Verlag B", categories: ["Comedy"],
                           share: CoListened.tasteShare)]
        // Same listening time, same single show: the subscription's author leads.
        #expect(PodcastRecommendationsStore.weightedAuthors(shows, listening: listening)
                == ["Verlag A", "Verlag B"])
        #expect(PodcastRecommendationsStore.weightedCategories(shows, listening: listening)
                == ["History", "Comedy"])
        // Exactly twice. The factor applies to the whole weight, not to the
        // listening time alone (every show carries a one as base, so that a
        // new subscription counts at all): at 201 s it is level, only above
        // that does the co-listened show win.
        let tie = [shows[0], Taste(id: "heard", author: "Verlag B", categories: [],
                                   share: CoListened.tasteShare)]
        #expect(PodcastRecommendationsStore.weightedAuthors(tie, listening: ["own": 100, "heard": 202])
                .first == "Verlag B")
        #expect(PodcastRecommendationsStore.weightedAuthors(tie, listening: ["own": 100, "heard": 200])
                .first == "Verlag A")
    }

    @Test("A co-listened show lifts an author without itself being a subscription")
    func coListenedLiftsAnAuthorWithoutSubscribing() {
        typealias Taste = PodcastRecommendationsStore.TasteShow
        let onlyOwn = [Taste(id: "own", author: "Verlag A", categories: [], share: 1)]
        #expect(PodcastRecommendationsStore.weightedAuthors(onlyOwn, listening: [:]) == ["Verlag A"])
        // The same set plus a co-listened show of another publisher: the
        // new publisher is in the list, the subscription stays in front.
        let withHeard = onlyOwn + [Taste(id: "heard", author: "Verlag B", categories: [],
                                         share: CoListened.tasteShare)]
        #expect(PodcastRecommendationsStore.weightedAuthors(withHeard, listening: [:])
                == ["Verlag A", "Verlag B"])
    }

    @Test("An entry without a feed address carries no show")
    func emptyFeedKeyIsIgnored() {
        let shows = CoListened.evaluate(listened: [Self.row("", playedAt: Self.now)],
                                     subscribedFeedKeys: [], hiddenFeedKeys: [], now: Self.now).shows
        #expect(shows.isEmpty)
    }

    @Test("The exclusion list belongs to the user and stays", .ownStores)
    func hiddenStoreKeeps() {
        #expect(CoListenedHiddenStore.feedKeys().isEmpty)
        for key in ["a", "b", "a"] { CoListenedHiddenStore.hide(feedKey: key, note: { _, _ in }) }
        #expect(CoListenedHiddenStore.feedKeys() == ["a", "b"])
    }

    /// Without its moment the list loses to the older one of another device.
    @Test("a show hidden notes the list among the choices that travel, one hidden already notes nothing", .ownStores)
    @MainActor
    func hidingIsNoted() {
        var noted: [[String]] = []
        for key in ["b", "a", "a"] {
            CoListenedHiddenStore.hide(feedKey: key) { value, choice in
                #expect(choice == AppStorageKeys.coListenedHidden)
                noted.append(value as? [String] ?? [])
            }
        }
        #expect(noted == [["b"], ["a", "b"]])
    }

    /// No subscription through the back door: the session half knows a show,
    /// the subscription stock does not, and that stays so, whatever the rule says.
    /// The session half lives in memory only, so the case leaves nothing: its
    /// one show is its own and is forgotten at the end.
    @Test("Co-listened does not reach the subscription stock")
    @MainActor
    func noSubscriptionThroughTheBackDoor() {
        let tag = UUID().uuidString.lowercased()
        let id = "co-\(tag)"
        let show = PodcastShow(id: id, title: "Co", author: nil, artworkURL: nil, description: nil,
                               feedURL: "https://co.example/\(tag)/feed",
                               episodes: [PodcastEpisode(guid: "rss:co-ep-\(tag)", title: "Ep",
                                                         audioURL: "https://co.example/\(tag)/1.mp3",
                                                         pubDate: 1, duration: 60)])
        BrowsedEpisodes.shared.remember(show: show)
        defer { BrowsedEpisodes.shared.forget(showId: id) }
        #expect(BrowsedEpisodes.shared.sessionShows().contains { $0.id == id })
        #expect(!PodcastSubscriptions.shared.shows.contains { $0.id == id })
        #expect(!PodcastAutoContinue.allShows().contains { $0.id == id })
        #expect(!PodcastShowSources.ownedFeedKeys().contains(PodcastIdentity.normalizeFeedURL(show.feedURL)))
    }

    /// Per file, the lines that call `name(`; its definition is no call.
    nonisolated static func calls(of name: String, in texts: [String: String]) -> [String: Int] {
        var found: [String: Int] = [:]
        for (file, text) in texts {
            let calls = text.split(separator: "\n").filter {
                $0.contains("\(name)(") && !$0.contains("func \(name)(")
            }.count
            if calls > 0 { found[file] = calls }
        }
        return found
    }
}
#endif
