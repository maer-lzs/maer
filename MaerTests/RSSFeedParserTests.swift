// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Tests for the RSS/Atom parsing of podcast feeds. The code path that is
/// most likely to break on real (often sloppy) feeds.
struct RSSFeedParserTests {

    private func parse(_ xml: String) -> PodcastShow? {
        RSSFeedParser(feedURL: "https://example.com/feed.xml")
            .parse(Data(xml.utf8))
    }

    @Test func parsesShowAndEpisodes() throws {
        let show = try #require(parse("""
        <rss><channel>
          <title>My Show</title>
          <itunes:author>Jane Doe</itunes:author>
          <itunes:image href="https://example.com/show.jpg"/>
          <item>
            <title>Episode One</title>
            <guid>ep-1</guid>
            <pubDate>Wed, 01 Jul 2026 08:00:00 +0000</pubDate>
            <itunes:duration>1:02:03</itunes:duration>
            <enclosure url="https://example.com/1.mp3" type="audio/mpeg"/>
          </item>
        </channel></rss>
        """))
        #expect(show.title == "My Show")
        #expect(show.author == "Jane Doe")
        #expect(show.artworkURL == "https://example.com/show.jpg")
        #expect(show.episodes.count == 1)
        let ep = show.episodes[0]
        #expect(ep.title == "Episode One")
        #expect(ep.audioURL == "https://example.com/1.mp3")
        #expect(ep.duration == 3723)                      // 1*3600 + 2*60 + 3
        #expect(ep.guid.hasPrefix("rss:"))
        #expect(ep.pubDate > 0)
    }

    @Test("Duration as plain seconds and as MM:SS")
    func parsesDurationFormats() throws {
        let secs = try #require(parse(feed(duration: "600")))
        #expect(secs.episodes[0].duration == 600)
        let mmss = try #require(parse(feed(duration: "12:30")))
        #expect(mmss.episodes[0].duration == 750)
    }

    @Test("An item without an audio enclosure is kept as a text-only episode")
    func keepsItemsWithoutAudio() throws {
        let show = try #require(parse("""
        <rss><channel><title>S</title>
          <item><title>No audio</title><guid>x</guid></item>
          <item><title>Has audio</title><guid>y</guid>
            <enclosure url="https://example.com/a.mp3" type="audio/mpeg"/></item>
        </channel></rss>
        """))
        // BOTH stay. The text item is kept,
        // marked non-playable; the audio item stays playable.
        #expect(show.episodes.count == 2)
        let text = try #require(show.episodes.first { $0.title == "No audio" })
        #expect(!text.isPlayable)
        #expect(text.audioURL.isEmpty)
        let audio = try #require(show.episodes.first { $0.title == "Has audio" })
        #expect(audio.isPlayable)
    }

    @Test func handlesCDATAAndMissingFields() throws {
        let show = try #require(parse("""
        <rss><channel><title><![CDATA[Show & Co]]></title>
          <item><title><![CDATA[Folge <b>1</b>]]></title><guid>g1</guid>
            <enclosure url="https://example.com/a.mp3"/></item>
        </channel></rss>
        """))
        #expect(show.title == "Show & Co")
        #expect(show.episodes[0].title.contains("Folge"))
        #expect(show.episodes[0].duration == 0)           // unbekannt → 0
    }

    @Test("an Atom entry brings its enclosure as a link and a date with fractions of a second", arguments: [
        "2026-01-02T10:00:00Z", "2026-01-02T10:00:00.5Z", "2026-01-02T11:00:00.123456789+01:00",
    ])
    func anAtomEntryPlays(published: String) throws {
        let show = try #require(parse("""
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Atom</title>
          <entry>
            <title>One</title>
            <id>e1</id>
            <published>\(published)</published>
            <link rel="alternate" type="text/html" href="https://example.com/e1"/>
            <link rel="enclosure" type="image/png" href="https://example.com/1.png"/>
            <link rel="enclosure" type="audio/mpeg" href="/audio/1.mp3"/>
          </entry>
        </feed>
        """))
        let episode = try #require(show.episodes.first)
        #expect(URL(string: episode.audioURL)?.path == "/audio/1.mp3" && URL(string: episode.audioURL)?.host != nil, "\(episode.audioURL)")
        #expect(episode.pubDate == 1_767_348_000_000, "\(episode.pubDate)")
    }

    @Test("of several transcripts the first one the app can read is taken, and its address and the chapters' are read against the feed", arguments: [
        (#"<podcast:transcript url="/t.html" type="text/html"/><podcast:transcript url="/t.vtt" type="text/vtt"/><podcast:transcript url="/t.srt" type="application/x-subrip"/>"#, "/t.vtt"),
        (#"<podcast:transcript url="/t.txt" type="text/plain"/><podcast:transcript url="/t.srt"/>"#, "/t.srt"),
        (#"<podcast:transcript url="/t.html" type="text/html"/>"#, "/t.html"),
        (#"<podcast:transcript url="/t.json" type="application/json"/><podcast:transcript url="/t.vtt" type="text/vtt"/>"#, "/t.json"),
    ])
    func theReadableTranscriptIsTaken(tags: String, taken: String) throws {
        let show = try #require(parse("""
        <rss version="2.0" xmlns:podcast="https://podcastindex.org/namespace/1.0"><channel><title>T</title>
          <item><title>One</title><guid>e1</guid><enclosure url="https://example.com/1.mp3" type="audio/mpeg"/>
          <podcast:chapters url="/c.json" type="application/json+chapters"/>\(tags)</item>
        </channel></rss>
        """))
        let episode = try #require(show.episodes.first)
        let transcriptAddress = try #require(episode.transcriptURL)
        let transcript = try #require(URL(string: transcriptAddress))
        #expect(transcript.path == taken && transcript.host != nil, "\(transcript)")
        let chaptersAddress = try #require(episode.chaptersURL)
        let chapters = try #require(URL(string: chaptersAddress))
        #expect(chapters.path == "/c.json" && chapters.host != nil, "\(chapters)")
    }

    /// Atom writes a title or a text as XHTML too: elements inside the
    /// element, not text alone.
    @Test("a title with elements inside is read whole, for a show and for an episode", arguments: [
        ("<div xmlns=\"http://www.w3.org/1999/xhtml\">Whole <b>title</b></div>", "Whole title"),
        ("<div xmlns=\"http://www.w3.org/1999/xhtml\"><b>Whole</b> title</div>", "Whole title"),
        ("\n  <xhtml:div xmlns:xhtml=\"http://www.w3.org/1999/xhtml\">\n    Whole<xhtml:br/>title\n  </xhtml:div>\n", "Whole title"),
        ("<div>One <title>title</title> and <link>more</link></div>", "One title and more"),
        ("Plain title", "Plain title"),
        ("Plain &lt;b&gt;title&lt;/b&gt;", "Plain <b>title</b>"),
    ])
    func aTitleWithElementsIsReadWhole(written: String, read: String) throws {
        let show = try #require(parse("""
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title type="xhtml">\(written)</title>
          <link>https://example.com/show</link>
          <entry>
            <title type="xhtml">\(written)</title>
            <id>e1</id>
            <link>https://example.com/e1</link>
            <enclosure url="https://example.com/1.mp3" type="audio/mpeg"/>
          </entry>
        </feed>
        """))
        #expect(show.title == read)
        #expect(show.link == "https://example.com/show")
        let episode = try #require(show.episodes.first)
        #expect(episode.title == read)
        #expect(episode.link == "https://example.com/e1", "an element inside the title counts as one of the episode")
        #expect(episode.guid.hasSuffix(":e1") && episode.isPlayable)
    }

    @Test("a description with elements inside keeps its words, apart where they stood in blocks")
    func aDescriptionWithElementsIsReadWhole() throws {
        let show = try #require(parse("""
        <rss><channel><title>S</title>
          <description><p>About <i>the</i> show.</p><p>Second.</p></description>
          <item><title>E</title><guid>g</guid>
            <description><p>First.</p><p>Second.</p></description>
            <enclosure url="https://example.com/a.mp3"/></item>
        </channel></rss>
        """))
        func words(_ text: String?) -> [String] { (text ?? "").split(whereSeparator: \.isWhitespace).map(String.init) }
        #expect(words(show.description) == ["About", "the", "show.", "Second."])
        #expect(words(show.episodes.first?.description) == ["First.", "Second."])
    }

    private func feed(duration: String) -> String {
        """
        <rss><channel><title>S</title>
          <item><title>E</title><guid>g</guid>
            <itunes:duration>\(duration)</itunes:duration>
            <enclosure url="https://example.com/a.mp3" type="audio/mpeg"/></item>
        </channel></rss>
        """
    }

    // MARK: - Pure helpers

    @Test("enclosure acceptance — audio/video/octet-stream heuristic")
    func enclosureAcceptance() {
        #expect(RSSFeedParser.acceptsEnclosure(type: "audio/mpeg", url: "https://x.example/a.mp3"))
        #expect(RSSFeedParser.acceptsEnclosure(type: "video/mp4", url: "https://x.example/v.mp4"))
        #expect(RSSFeedParser.acceptsEnclosure(type: nil, url: "https://x.example/a"))
        #expect(RSSFeedParser.acceptsEnclosure(
            type: "application/octet-stream", url: "https://x.example/e.mp3"))
        #expect(RSSFeedParser.acceptsEnclosure(
            type: "application/octet-stream", url: "https://x.example/e.mp3?token=1"))
        #expect(!RSSFeedParser.acceptsEnclosure(
            type: "application/octet-stream", url: "https://x.example/page.html"))
        #expect(!RSSFeedParser.acceptsEnclosure(type: "text/html", url: "https://x.example/e.mp3"))
        #expect(!RSSFeedParser.acceptsEnclosure(type: "image/jpeg", url: "https://x.example/c.jpg"))
    }

    @Test("URL resolution against the feed base")
    func urlResolution() {
        let base = "https://example.com/podcast/feed.xml"
        #expect(RSSFeedParser.resolved("media/ep1.mp3", against: base)
                == "https://example.com/podcast/media/ep1.mp3")
        #expect(RSSFeedParser.resolved("/root/ep.mp3", against: base)
                == "https://example.com/root/ep.mp3")
        #expect(RSSFeedParser.resolved("https://cdn.example/a.mp3", against: base)
                == "https://cdn.example/a.mp3")
        // Loose input gets percent-encoded and resolved (iOS 26 lenient URL
        // parsing); an unparseable BASE passes the raw value through.
        #expect(RSSFeedParser.resolved("nicht url ähnlich %", against: base)
                == "https://example.com/podcast/nicht%20url%20%C3%A4hnlich%20%25")
        #expect(RSSFeedParser.resolved("media/ep1.mp3", against: "") == "media/ep1.mp3")
    }
}
#endif
