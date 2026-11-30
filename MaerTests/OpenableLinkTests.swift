// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A link a feed names opens only as http or https with a host and without
/// user or password; any other is no button at all.
struct OpenableLinkTests {
    @Test("a link with a user or a password is no button")
    func credentialsAreRefused() {
        for text in ["https://user:pass@host.example/x", "https://user@host.example/", "https://:pass@host.example/"] {
            #expect(OpenableLink.url(text) == nil, "\(text) would open")
        }
    }

    @Test("a scheme other than http and https, or a link without a host, is no button")
    func otherSchemesAndNoHostAreRefused() {
        for text in ["javascript:alert(1)", "tel:+491234", "file:///etc/hosts", "maer://resume", "https:///path", "https://"] {
            #expect(OpenableLink.url(text) == nil, "\(text) would open")
        }
    }

    @Test("a feed with credentials in all four links gives no button for any of them")
    @MainActor
    func theFeedsFourLinksAreRefused() throws {
        let feed = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:podcast="https://podcastindex.org/namespace/1.0">
        <channel>
        <title>Show</title>
        <link>https://user:pass@show.example/</link>
        <podcast:funding url="https://user:pass@fund.example/">Support</podcast:funding>
        <item>
        <title>One</title>
        <guid>one</guid>
        <link>https://user:pass@episode.example/page</link>
        <podcast:transcript url="https://user:pass@episode.example/t.vtt" type="text/vtt"/>
        <enclosure url="https://cdn.example/a.mp3" type="audio/mpeg" length="1"/>
        </item>
        </channel>
        </rss>
        """
        let show = try #require(RSSFeedParser(feedURL: "https://show.example/feed.xml").parse(Data(feed.utf8)))
        let episode = try #require(show.episodes.first)
        let values = [episode.link, episode.transcriptURL, show.link, show.funding?.first?.url]
        #expect(values.allSatisfy { $0 != nil }, "the precondition: the feed names all four")
        for value in values.compactMap({ $0 }) {
            #expect(OpenableLink.url(value) == nil, "\(value) would open")
        }
    }

    @Test("Fence: the pages of a show and an episode open no link past the rule", .needsTheSources)
    func noLinkOpensPastTheRule() throws {
        for file in ["Sources/Views/Podcasts/PodcastEpisodeDetailView.swift", "Sources/Views/Podcasts/PodcastShowView.swift"] {
            let lines = try SourceTree.text(SourceTree.root.appendingPathComponent(file)).components(separatedBy: "\n")
            var links = 0
            for (index, line) in lines.enumerated() where line.contains("Link(destination:") {
                links += 1
                #expect(index > 0 && lines[index - 1].contains("OpenableLink.url("),
                        "\(file):\(index + 1) opens a link the rule did not let through")
            }
            #expect(links == 2, "\(file): the precondition: two links")
            #expect(!lines.contains { $0.contains("openURL") }, "\(file) opens through openURL past the rule")
        }
    }

    // MARK: - What must keep working

    @Test("an ordinary https link stays character for character")
    func anOrdinaryLinkStays() {
        let text = "https://show.example/page/one?x=1&y=two#t=30"
        #expect(OpenableLink.url(text)?.absoluteString == text)
    }

    @Test("http without credentials stays")
    func plainHTTPStays() {
        #expect(OpenableLink.url("http://show.example/")?.absoluteString == "http://show.example/")
    }

    @Test("an @ in the query or encoded in the path is no user")
    func anAtElsewhereStays() {
        for text in ["https://show.example/?mail=a@b.example", "https://show.example/a%40b"] {
            #expect(OpenableLink.url(text)?.absoluteString == text, "\(text) was refused")
        }
    }

    @Test("a port stays")
    func aPortStays() {
        #expect(OpenableLink.url("https://show.example:8443/x")?.absoluteString == "https://show.example:8443/x")
    }
}
#endif
