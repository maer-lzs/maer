// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The Browse page holds one row per area and a tile per source: the
/// mosaic of the lists from the first covers of the source, its name below.
struct BrowseSourceCoversTests {
    private static func url(_ n: Int) -> URL { URL(string: "https://covers.test/\(n).jpg")! }

    @Test("the tile shows the first three different covers of its source, in order")
    func theFirstThreeCovers() {
        let candidates: [BrowseSourceCovers.Candidate] = [
            .cover(Self.url(1)), .cover(nil), .cover(Self.url(1)), .cover(Self.url(2)), .cover(Self.url(3)), .cover(Self.url(4)),
        ]
        #expect(BrowseSourceCovers.covers(candidates, fetched: [:]) == [Self.url(1), Self.url(2), Self.url(3)])
        #expect(BrowseSourceCovers.covers([.cover(Self.url(5)), .cover(Self.url(6))], fetched: [:]) == [Self.url(5), Self.url(6)],
                "two covers leave the third field to the color")
        #expect(BrowseSourceCovers.covers([], fetched: [:]).isEmpty)
    }

    @Test("a feed without its own image takes the image fetched for it, a feed without one is passed over")
    func aFeedTakesItsFetchedImage() {
        let candidates: [BrowseSourceCovers.Candidate] = [.feed("a"), .feed("b"), .feed("c"), .cover(Self.url(7))]
        #expect(BrowseSourceCovers.covers(candidates, fetched: [:]) == [Self.url(7)], "a feed not fetched yet shows nothing yet")
        let fetched: [String: URL?] = ["a": Self.url(8), "b": URL?.none]
        #expect(BrowseSourceCovers.covers(candidates, fetched: fetched) == [Self.url(8), Self.url(7)])
    }

    @Test("the page fetches only the feeds it needs for three covers, and a feed without an image only once")
    func onlyTheFeedsItNeeds() {
        let candidates: [BrowseSourceCovers.Candidate] = [.cover(Self.url(1)), .feed("a"), .feed("b"), .feed("c"), .feed("d")]
        #expect(BrowseSourceCovers.feedsToFetch(candidates, fetched: [:]) == ["a", "b"])
        #expect(BrowseSourceCovers.feedsToFetch(candidates, fetched: ["a": URL?.none]) == ["b", "c"],
                "a feed without an image is not asked again, the next one is")
        #expect(BrowseSourceCovers.feedsToFetch(candidates, fetched: ["a": Self.url(2), "b": Self.url(3)]).isEmpty, "three covers stand")
        #expect(BrowseSourceCovers.feedsToFetch([.cover(Self.url(1)), .cover(Self.url(2)), .cover(Self.url(3)), .feed("a")],
                                                fetched: [:]).isEmpty)
    }

    @Test("a show with its own image shows it, one without asks its feed, as its tile does")
    func aShowsCandidate() {
        #expect(BrowseSourceCovers.candidate(artworkURL: "https://covers.test/9.jpg", feedURL: "f") == .cover(Self.url(9)))
        #expect(BrowseSourceCovers.candidate(artworkURL: nil, feedURL: "f") == .feed("f"))
    }

    @Test("an empty tile shows the glyph of its area")
    func theGlyphOfTheArea() {
        #expect(BrowseSourceCovers.glyph(for: .books) == "book.closed")
        #expect(BrowseSourceCovers.glyph(for: .podcasts) == "waveform.and.mic")
        #expect(BrowseSourceCovers.glyph(for: .music) == "music.note.list")
    }
}

struct BrowseSourceTileFenceTests {
    private static func page() throws -> String {
        SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/BrowseRow.swift")))
    }

    private static func tile() throws -> String {
        try #require(try page().components(separatedBy: "struct BrowseSourceTile").dropFirst().first,
                     "the page has no tile of a source")
    }

    @Test("Fence: the Browse page draws one row per area with a tile per source, no row of content per source", .needsTheSources)
    func oneRowPerArea() throws {
        let page = try Self.page()
        let flat = page.components(separatedBy: .whitespacesAndNewlines).joined()
        #expect(!page.contains("BrowseLane"), "a source is a row of its content again")
        #expect(flat.contains("ForEach(inGroup){sectioninentry(section).cardRowSlot()}"), "an area is not one row of its sources")
        #expect(page.contains(".accessibilityIdentifier(\"browse-source-\\(section.rawValue)\")"))
    }

    @Test("Fence: the tile of a source is the mosaic of the lists with its name, and it opens the page of the source", .needsTheSources)
    func theTileIsTheMosaic() throws {
        let tile = try Self.tile()
        #expect(tile.contains("PlaylistArtwork(playlistID:"))
        #expect(tile.contains("NavigationLink(value: destination)"))
        #expect(tile.contains("BrowseSourceCovers.covers("))
        #expect(tile.contains("glyph: BrowseSourceCovers.glyph(for:"))
        #expect(tile.contains(".dynamicTypeSize(...DynamicTypeSize.accessibility1)"),
                "in the largest sizes the name breaks inside its words, as on no other card")
    }

    @Test("Fence: the images of the feeds come from the feed after the tile stood, a feed without one stays known", .needsTheSources)
    func theFeedsAreFetched() throws {
        let tile = try Self.tile()
        #expect(tile.contains("BrowseSourceCovers.feedsToFetch("))
        #expect(tile.contains("TileDwell.standing"))
        #expect(tile.contains("FeedArtwork.channelImage(feedURL:"), "the tile asks the feed past the lookup of the feed tiles")
        #expect(tile.contains("fetched.updateValue("), "a feed without an image is forgotten and asked again")
    }
}
#endif
