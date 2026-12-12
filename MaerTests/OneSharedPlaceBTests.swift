// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The second part of the copies that now stand in one place.
struct OneSharedPlaceBTests {
    private static func text(_ path: String) throws -> String {
        try SourceTree.text(SourceTree.root.appendingPathComponent(path))
    }

    private static func count(_ needle: String, under folder: String) -> Int {
        ProjectFileIntegrityTests.sourceFiles()
            .filter { $0.path.contains("/\(folder)/") }
            .compactMap { try? SourceTree.text($0) }
            .reduce(0) { $0 + $1.components(separatedBy: needle).count - 1 }
    }

    @Test("the status line of a book is built in one place", .needsTheSources)
    func oneBookStatus() throws {
        #expect(!(try Self.text("Sources/Views/BookDetailScreen.swift").contains("listened\"))")))
    }

    @Test("the progress of an episode is read in one place", .needsTheSources)
    func oneEpisodeFraction() {
        #expect(Self.count("if case .inProgress(let", under: "Views") == 0)
    }

    @Test("the corner badge of a show cover and the mirror words stand once", .needsTheSources)
    func oneShowBadge() throws {
        let grid = try Self.text("Sources/Views/Podcasts/LatestEpisodesGrid.swift")
        #expect(!grid.contains("\"YouTube\""))
        #expect(!grid.contains("func showBadgeURL"))
    }

    @Test("the LIVE badge is one component", .needsTheSources)
    func oneLiveBadge() {
        #expect(Self.count("Text(verbatim: \"LIVE\")", under: "Sources") == 1)
    }

    @Test("a curated feed becomes a tile in one place", .needsTheSources)
    func oneCuratedTile() {
        #expect(Self.count("artworkURL: entry.artworkURL, feedURL: entry.feedURL", under: "Views") == 0)
    }

    @Test("the status line of a book: an override wins, nothing heard says nothing")
    func theBookStatus() {
        #expect(bookStatusText(nil, duration: 100, finished: true) == String(localized: "Completed"))
        #expect(bookStatusText(nil, duration: 100) == "")
        let done = BookProgress(fraction: 1, isFinished: true, lastUpdate: 1)
        #expect(bookStatusText(done, duration: 100) == String(localized: "Completed"))
        #expect(bookStatusText(done, duration: 100, finished: false) != String(localized: "Completed"))
    }

    @Test("the share heard of an episode")
    func theEpisodeFraction() {
        #expect(EpisodePlayState.inProgress(fraction: 0.3, remaining: 10).progressFraction == 0.3)
        #expect(EpisodePlayState.played.progressFraction == nil)
        #expect(EpisodePlayState.unplayed.progressFraction == nil)
    }

    @Test("the show cover badge only where it differs from the tile")
    func theShowBadge() {
        #expect(episodeShowBadgeURL(showArtwork: "https://a/s.jpg", tileCover: URL(string: "https://a/s.jpg")) == nil)
        #expect(episodeShowBadgeURL(showArtwork: "https://a/s.jpg", tileCover: URL(string: "https://a/e.jpg"))
                == URL(string: "https://a/s.jpg"))
        #expect(episodeShowBadgeURL(showArtwork: nil, tileCover: nil) == nil)
    }

    @Test("a curated feed as a search result, one to one")
    func theCuratedResult() {
        var entry = HoerspielCuration.Entry(title: "T", author: "A", feedURL: "https://f/feed")
        entry.artworkURL = "https://f/a.jpg"
        let result = PodcastSearchResult(curated: entry)
        #expect([result.title, result.author, result.artworkURL, result.feedURL] == ["T", "A", "https://f/a.jpg", "https://f/feed"])
    }

    @Test("an episode only the server's feed carries maps like every episode")
    func theServerFeedEpisode() {
        let show = PodcastShow(id: "feed:x", title: "Show", author: nil, artworkURL: nil, description: nil,
                               feedURL: "https://f/feed", episodes: [])
        let episode = PodcastEpisode.fromServerFeed(feedURL: show.feedURL, id: "g1", title: "E",
                                                    enclosureURL: "https://f/e.mp3", publishedAt: 1_700_000_000_000, duration: 60)
        let item = podcastLibraryItem(show: show, episode: episode)
        #expect(item.id == "rss:" + PodcastIdentity.feedKey(show.feedURL) + ":g1")
        #expect(item.media?.metadata?.seriesName == "Show")
        #expect(item.media?.metadata?.description == nil)
        #expect(item.addedAt == 1_700_000_000_000)
        #expect(item.media?.tracks?.first?.contentUrl == "https://f/e.mp3")
    }

    @Test("a kept episode without a known length has none")
    func theKeptEntry() {
        let kept = BrowsedEpisodes.Kept(guid: "rss:k:g", feedURL: "https://f/feed", showTitle: "Show",
                                        episodeTitle: "E", audioURL: "https://f/e.mp3", duration: 0)
        #expect(kept.libraryItem().media?.duration == nil)
        #expect(kept.libraryItem().media?.metadata?.seriesName == "Show")
    }

    @Test("a kept episode becomes an entry in one place", .needsTheSources)
    func oneKeptEntry() throws {
        #expect(!(try Self.text("Sources/Providers/RSSProvider.swift").contains("title: kept.episodeTitle")))
    }
}
#endif
