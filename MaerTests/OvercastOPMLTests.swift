// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The reader on the frozen fixtures under `Fixtures/ForeignImport`,
/// built from the format description; the real export is the
/// acceptance, not the precondition. The same files go to the source
/// watch, so the expectations here are the ones it checks.
struct OvercastOPMLTests {
    /// An Overcast export with one episode whose progress is `raw`.
    static func oneEpisode(progress raw: String?, played: Bool = false) -> Data {
        let progress = raw.map { " progress=\"\($0)\"" } ?? ""
        let flag = played ? " played=\"1\"" : ""
        return Data("""
        <?xml version="1.0"?><opml version="1.0"><body>
        <outline text="Show" type="rss" xmlUrl="https://example.test/feed.xml">
        <outline type="podcast-episode" title="E" enclosureUrl="https://example.test/e.mp3"\(progress)\(flag) userUpdatedDate="2026-12-01T10:00:00-0500"/>
        </outline></body></opml>
        """.utf8)
    }

    @Test("a progress that is no finite number reads as 0: inf, infinity, 1e400, nan, -inf")
    func aProgressThatIsNoNumberReadsAsZero() throws {
        for raw in ["inf", "infinity", "1e400", "nan", "-inf"] {
            let state = try #require(OvercastOPML.parse(Self.oneEpisode(progress: raw))?.states.first)
            #expect(state.position == 0, "\(raw) reads as \(state.position)")
        }
    }

    @Test("an episode with progress inf does not come in as played")
    func anInfiniteProgressIsNotPlayed() throws {
        let state = try #require(OvercastOPML.parse(Self.oneEpisode(progress: "inf"))?.states.first)
        #expect(state.position == 0 && !state.finished)
        #expect(ForeignStateMerge.adopt(local: nil, foreign: state, duration: 1_800) == nil, "a progress that is no number came in")
    }

    @Test("what stays: 120 is 120 and in progress, no progress is 0, played stays played")
    func whatStays() throws {
        let plain = try #require(OvercastOPML.parse(Self.oneEpisode(progress: "120"))?.states.first)
        #expect(plain.position == 120)
        let missing = try #require(OvercastOPML.parse(Self.oneEpisode(progress: nil))?.states.first)
        #expect(missing.position == 0)
        let played = try #require(OvercastOPML.parse(Self.oneEpisode(progress: "300", played: true))?.states.first)
        #expect(played.finished)
    }

    @Test("extended OPML: feeds in file order, positions per episode with show")
    func extendedYieldsFeedsAndStates() throws {
        let extended = try CorpusFixture.data("overcast-extended", ext: "opml", subdirectory: "ForeignImport")
        let doc = try #require(OvercastOPML.parse(extended))
        #expect(doc.feedURLs == ["https://a.example/rss", "https://b.example/rss"])
        #expect(doc.states.count == 3)
        let a1 = doc.states[0]
        #expect(a1.feedURL == "https://a.example/rss")
        #expect(a1.enclosureURL == "https://a.example/1.mp3")
        #expect(a1.episodeLink == "https://a.example/ep/1")
        #expect(a1.episodeTitle == "A1")
        #expect(a1.position == 612)
        #expect(!a1.finished)
        #expect(a1.episodeGUID == nil)
        #expect(a1.stampedAt == 1_706_781_600_000)
        let a2 = doc.states[1]
        #expect(a2.finished && a2.position == 0)
        // `B1` carries no timestamp: may only fill in later.
        #expect(doc.states[2].stampedAt == nil)
        #expect(doc.states[2].feedURL == "https://b.example/rss")
    }

    @Test("a state names its show by the title the file gives the feed, and none where the file gives none")
    func aStateNamesItsShow() throws {
        let named = try #require(OvercastOPML.parse(Self.oneEpisode(progress: "120"))?.states.first)
        #expect(named.showTitle == "Show", "the title beside the feed is not handed on")
        let untitled = Data(#"<opml version="1.0"><body><outline type="rss" xmlUrl="https://example.test/feed.xml"><outline type="podcast-episode" title="E" progress="120"/></outline></body></opml>"#.utf8)
        let state = try #require(OvercastOPML.parse(untitled)?.states.first)
        #expect(state.showTitle == nil)
    }

    @Test("the own export file reads back with GUID and milliseconds")
    func ownExportFixture() throws {
        let data = try CorpusFixture.data("maer-export", ext: "opml", subdirectory: "ForeignImport")
        let doc = try #require(OvercastOPML.parse(data))
        #expect(doc.feedURLs == ["https://free.example/rss", "https://plain.example/rss"])
        #expect(doc.states.map(\.episodeGUID) == ["one", "two", "three"])
        #expect(doc.states[0].stampedAt == 1_706_781_600_500)
        #expect(doc.states[0].episodeTitle == "Episode <one> & more")
        #expect(doc.states[1].finished)
        #expect(doc.states[2].stampedAt == nil)
        #expect(doc.states.allSatisfy { $0.feedURL == "https://free.example/rss" })
    }

    @Test("a plain OPML stays the pure subscription import")
    func plainOPMLHasNoStates() throws {
        let plain = """
        <opml version="1.0"><body>
          <outline text="Folder">
            <outline type="rss" text="X" xmlUrl="https://x.example/rss"/>
            <outline type="rss" text="Y" xmlURL="https://y.example/rss"/>
          </outline>
        </body></opml>
        """
        let doc = try #require(OvercastOPML.parse(Data(plain.utf8)))
        #expect(doc.feedURLs == ["https://x.example/rss", "https://y.example/rss"])
        #expect(doc.states.isEmpty)
    }

    /// Red probe: a broken file yields nil, never the part before it.
    @Test("broken XML is nil, no half import")
    func brokenIsNil() {
        let broken = "<opml><body><outline type=\"rss\" xmlUrl=\"https://a.example/rss\">"
        #expect(OvercastOPML.parse(Data(broken.utf8)) == nil)
    }

    @Test("timestamps: ISO with zone, with fractions, otherwise nil")
    func moments() {
        #expect(OvercastOPML.momentMs("2024-02-01T10:00:00-00:00") == 1_706_781_600_000)
        #expect(OvercastOPML.momentMs("2024-02-01T10:00:00.500Z") == 1_706_781_600_500)
        #expect(OvercastOPML.momentMs("") == nil)
        #expect(OvercastOPML.momentMs("gestern") == nil)
        #expect(OvercastOPML.momentMs(nil) == nil)
    }

    @Test("an Overcast moment is a server moment: whole milliseconds, a fraction rounds down")
    func momentFollowsTheServerRule() {
        for raw in ["2023-05-01T12:00:00-00:00", "2023-05-01T12:00:00Z", "2023-05-01T12:00:00.999Z", "2023-05-01T12:00:00.9996Z"] {
            #expect(OvercastOPML.momentMs(raw) == ServerTimestamp.milliseconds(raw), "\(raw)")
        }
        #expect(OvercastOPML.momentMs("2023-05-01T12:00:00.999Z") == 1_682_942_400_999)
        #expect(OvercastOPML.momentMs(" ") == nil)
    }
}
#endif
