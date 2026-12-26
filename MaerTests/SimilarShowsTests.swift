// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import SwiftUI
@testable import Maer

/// "Similar Shows" under a show: first what the feed itself names
/// (podroll), else the chart of its genre as "More from <genre>", in the
/// show's language; a feed with access data never asks a directory.
@MainActor
struct SimilarShowsTests {
    static let feed = """
    <rss xmlns:podcast="https://podcastindex.org/namespace/1.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
    <channel><title>Show</title><language>de-DE</language><itunes:category text="Comedy"/>
    <podcast:podroll>
      <podcast:remoteItem feedGuid="a-guid" feedUrl="https://one.example/feed.xml" title="One"/>
      <podcast:remoteItem feedGuid="b-guid"/>
    </podcast:podroll>
    <item><title>E</title><guid>e1</guid><enclosure url="https://x.example/e.mp3" type="audio/mpeg"/></item>
    </channel></rss>
    """

    @Test("the reader keeps the podroll on the show; a feed without one has none")
    func reader() throws {
        let show = try #require(RSSFeedParser(feedURL: "https://show.example/feed.xml").parse(Data(Self.feed.utf8)))
        #expect(show.podroll == [PodcastRemoteItem(feedGuid: "a-guid", feedUrl: "https://one.example/feed.xml", title: "One"),
                                 PodcastRemoteItem(feedGuid: "b-guid", feedUrl: nil, title: nil)])
        let plain = try #require(RSSFeedParser(feedURL: "https://show.example/feed.xml")
            .parse(Data(Self.feed.replacingOccurrences(of: "podroll", with: "nothing").utf8)))
        #expect(plain.podroll == nil)
        let old = try JSONDecoder().decode(PodcastShow.self, from: Data(#"{"id":"x","title":"T","feedURL":"https://x","episodes":[]}"#.utf8))
        #expect(old.podroll == nil)
    }

    @Test("the plan: the podroll with addresses first, then the chart of the genre in the show's language")
    func planOpenApple() {
        let podroll = [PodcastRemoteItem(feedGuid: nil, feedUrl: "https://one.example/feed.xml", title: "One"),
                       PodcastRemoteItem(feedGuid: "b", feedUrl: nil, title: nil)]
        #expect(SimilarShows.plan(categories: ["Comedy"], language: "de-DE", podroll: podroll, directory: .itunes, guarded: false)
                == [.podroll([podroll[0]]), .charts(genreId: 1303, language: "de")])
        #expect(SimilarShows.plan(categories: ["Comedy"], language: "en", podroll: nil, directory: .podcastIndex, guarded: false)
                == [.trending(category: "Comedy", language: "en")])
        #expect(SimilarShows.plan(categories: ["Comedy"], language: nil, podroll: podroll, directory: .none, guarded: false)
                == [.podroll([podroll[0]])])
    }

    @Test("a kept answer leaves out what was subscribed since")
    func aKeptAnswerFollowsTheSubscriptions() {
        let picks = ["one", "two"].map { SimilarShows.Pick(feedURL: "https://\($0).example/feed.xml", title: $0, artworkURL: nil, fromPodroll: false) }
        let kept = SimilarShowsLoader.Answer(heading: "Similar", picks: picks)
        #expect(kept.without([]) == kept)
        #expect(kept.without(["https://one.example/feed.xml"]).picks == [picks[1]])
    }

    @Test("a feed with access data asks no directory, only its own podroll")
    func planGuarded() {
        let podroll = [PodcastRemoteItem(feedGuid: nil, feedUrl: "https://one.example/feed.xml", title: "One")]
        #expect(SimilarShows.plan(categories: ["Comedy"], language: "de", podroll: podroll, directory: .itunes, guarded: true)
                == [.podroll(podroll)])
        #expect(SimilarShows.plan(categories: ["Comedy"], language: "de", podroll: nil, directory: .itunes, guarded: true).isEmpty)
    }

    @Test("the pick: podroll first, without the show itself, the subscribed and doubles, at most six")
    func pick() {
        func p(_ url: String, podroll: Bool = false) -> SimilarShows.Pick {
            SimilarShows.Pick(feedURL: url, title: url, artworkURL: nil, fromPodroll: podroll)
        }
        let picked = SimilarShows.pick(podroll: [p("https://r.example/1", podroll: true)],
                                       directory: [p("https://own.example/feed"), p("https://sub.example/feed"),
                                                   p("https://r.example/1"), p("https://d.example/1"), p("https://d.example/2"),
                                                   p("https://d.example/3"), p("https://d.example/4"), p("https://d.example/5"),
                                                   p("https://d.example/6")],
                                       ownFeed: "https://own.example/feed", subscribed: ["https://sub.example/feed"])
        #expect(picked.map(\.feedURL) == ["https://r.example/1", "https://d.example/1", "https://d.example/2",
                                          "https://d.example/3", "https://d.example/4", "https://d.example/5"])
        #expect(picked.first?.fromPodroll == true)
    }

    @Test("the heading: Similar Shows with a podroll, More from the genre from the chart, nothing when empty")
    func heading() {
        #expect(SimilarShows.heading(podrollShown: true, genre: "Comedy") == String(localized: "Similar Shows"))
        #expect(SimilarShows.heading(podrollShown: false, genre: "Comedy") == String(localized: "More from \("Comedy")"))
        #expect(SimilarShows.heading(podrollShown: false, genre: nil) == String(localized: "Similar Shows"))
    }

    @Test("Fence: the section asks only when it appears, subscribes nothing, and the show page holds it under the episodes", .needsTheSources)
    func section() throws {
        let view = SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/Views/Podcasts/SimilarShowsSection.swift"), encoding: .utf8))
        #expect(view.contains(".task(id: show.feedURL)"))
        #expect(!view.contains("subscribe("), "the section subscribes")
        #expect(view.contains("RecommendationTile("))
        let page = SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/Views/Podcasts/PodcastShowView.swift"), encoding: .utf8))
        #expect(page.contains("SimilarShowsSection(show:"))
    }

    /// Three tiles beside three empty slots of the same row: without its
    /// slot a tile has no width in the row and shrinks to its cover's least
    /// size.
    @Test("a tile of the similar shows takes the slot of a card row")
    func tileTakesItsSlot() async throws {
        // An empty address of a picture, so nothing is fetched.
        let picks = (0..<3).map { SimilarShows.Pick(feedURL: "https://slot.example/\($0)", title: "Show", artworkURL: "", fromPodroll: false) }
        let tiles = hosted(SimilarShowsRow(answer: SimilarShowsLoader.Answer(heading: "Similar", picks: picks)))
        defer { tiles.isHidden = true }
        let slots = hosted(ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(0..<3, id: \.self) { _ in Color.clear.frame(height: 40).cardRowSlot() }
            }
            .padding(.horizontal)
        })
        defer { slots.isHidden = true }
        // SwiftUI names no moment when a hosted row is laid out.
        await eventually("the empty slots are laid out") { rowWidth(in: slots) > slots.bounds.width }
        await eventually("the tiles are as wide as their slots") { abs(rowWidth(in: tiles) - rowWidth(in: slots)) < 1 }
    }

    private func hosted(_ row: some View) -> UIWindow {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 600)
        window.rootViewController = UIHostingController(rootView: row)
        window.isHidden = false
        return window
    }

    /// The width of what scrolls in the window's one row.
    private func rowWidth(in window: UIWindow) -> CGFloat {
        window.layoutIfNeeded()
        func scroll(_ view: UIView) -> UIScrollView? {
            if let found = view as? UIScrollView { return found }
            for child in view.subviews {
                if let found = scroll(child) { return found }
            }
            return nil
        }
        return scroll(window)?.contentSize.width ?? 0
    }

    @Test("every chart genre names its topic in the device's language, never its lower-case key")
    func everyChartKeyNamesItsTopic() {
        for (key, id) in PodcastCategoryMapping.itunesGenreByApple.sorted(by: { $0.key < $1.key }) {
            guard let topic = SmartFolderSuggestion.appleTopics.first(where: { $0.lowercased() == key }) else {
                Issue.record("no topic stands for the chart genre \(key)")
                continue
            }
            #expect(PodcastCategoryMapping.topicName(forGenreId: id) == SmartFolderSuggestion.name(for: topic),
                    "\(key) \(id): \(PodcastCategoryMapping.topicName(forGenreId: id) ?? "nil")")
        }
    }

    @Test("a genre id outside the charts names nothing")
    func anUnknownGenreIdNamesNothing() {
        #expect(PodcastCategoryMapping.topicName(forGenreId: 9999) == nil)
    }

    @Test("a feed category without a topic stays as the feed wrote it, an Apple topic is named")
    func aForeignCategoryStaysAsGiven() {
        #expect(SmartFolderSuggestion.name(for: "Krimi") == "Krimi")
        #expect(SmartFolderSuggestion.name(for: "KRIMI aus Bayern") == "KRIMI aus Bayern")
        #expect(SmartFolderSuggestion.name(for: "Technology") == String(localized: "Technology"))
    }
}
#endif
