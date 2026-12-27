// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
import SwiftUI
@testable import Maer

/// The Browse page holds one row per area and a tile per source: the
/// mosaic of the lists from the first covers of the source, its name below.
struct BrowseSourceCoversTests {
    private static func url(_ n: Int) -> URL { URL(string: "https://covers.test/\(n).jpg")! }

    @Test("the tile shows the first four different covers of its source, in order")
    func theFirstFourCovers() {
        let candidates: [BrowseSourceCovers.Candidate] = [
            .cover(Self.url(1)), .cover(nil), .cover(Self.url(1)), .cover(Self.url(2)), .cover(Self.url(3)), .cover(Self.url(4)),
            .cover(Self.url(5)),
        ]
        #expect(BrowseSourceCovers.covers(candidates, fetched: [:]) == [Self.url(1), Self.url(2), Self.url(3), Self.url(4)])
        #expect(BrowseSourceCovers.covers([.cover(Self.url(5)), .cover(Self.url(6))], fetched: [:]) == [Self.url(5), Self.url(6)],
                "two covers are two, the mosaic fills its square with them")
        #expect(BrowseSourceCovers.covers([], fetched: [:]).isEmpty)
    }

    @Test("a feed without its own image takes the image fetched for it, a feed without one is passed over")
    func aFeedTakesItsFetchedImage() {
        let candidates: [BrowseSourceCovers.Candidate] = [.feed("a"), .feed("b"), .feed("c"), .cover(Self.url(7))]
        #expect(BrowseSourceCovers.covers(candidates, fetched: [:]) == [Self.url(7)], "a feed not fetched yet shows nothing yet")
        let fetched: [String: URL?] = ["a": Self.url(8), "b": URL?.none]
        #expect(BrowseSourceCovers.covers(candidates, fetched: fetched) == [Self.url(8), Self.url(7)])
    }

    @Test("the page fetches only the feeds it needs for four covers, and a feed without an image only once")
    func onlyTheFeedsItNeeds() {
        let candidates: [BrowseSourceCovers.Candidate] = [.cover(Self.url(1)), .feed("a"), .feed("b"), .feed("c"), .feed("d"), .feed("e")]
        #expect(BrowseSourceCovers.feedsToFetch(candidates, fetched: [:]) == ["a", "b", "c"])
        #expect(BrowseSourceCovers.feedsToFetch(candidates, fetched: ["a": URL?.none]) == ["b", "c", "d"],
                "a feed without an image is not asked again, the next one is")
        #expect(BrowseSourceCovers.feedsToFetch(candidates, fetched: ["a": Self.url(2), "b": Self.url(3), "c": Self.url(4)]).isEmpty, "four covers stand")
        #expect(BrowseSourceCovers.feedsToFetch([.cover(Self.url(1)), .cover(Self.url(2)), .cover(Self.url(3)), .cover(Self.url(4)), .feed("a")],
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

@MainActor
struct BrowseSourceTileFenceTests {
    @Test("the Browse page draws one row per area, in it one block per source of the area")
    func oneRowPerArea() async {
        let sections: [BrowseSection] = [.librivox, .gutenberg, .charts, .classical]
        var drawn: [BrowseSection] = []
        let shown = ViewWindow(BrowseColumns(sections: sections) { section in
            let _ = drawn.append(section)
            Color.clear.frame(width: 60, height: 60)
        }, size: CGSize(width: 390, height: 800))
        defer { shown.close() }
        await eventually("a row per area") { shown.scrolls.map(\.rows.count) == [3] }
        #expect(Set(drawn) == Set(sections), "a source is missing, or one stands that was not asked for")
    }

    @Test("the page hands over every section it shows, and each source is its own tile onto its own surface", .ownStores)
    func everySourceIsItsTile() {
        let page = BrowsePage(freeCatalogStore: FreeCatalogStore(online: { false }),
                              playerCoordinator: CoordinatorRig.make(provider: MockProvider()))
        let handed = ViewParts.drawn(in: page.body) { $0 as? [BrowseSection] }
        #expect(!page.sections.isEmpty)
        #expect(handed.first == page.sections)
        for section in BrowseSection.allCases {
            let entry = page.entry(section)
            let podcasts = ViewParts.parts(of: BrowseSourceTile<PodcastRoute>.self, in: entry)
                .map { ($0.mosaicID, $0.glyphGroup, BrowseDestination.podcasts($0.destination)) }
            let music = ViewParts.parts(of: BrowseSourceTile<MusicRoute>.self, in: entry)
                .map { ($0.mosaicID, $0.glyphGroup, BrowseDestination.music($0.destination)) }
            let books = ViewParts.parts(of: BrowseSourceTile<FreeAudiobooksRoute>.self, in: entry)
                .map { ($0.mosaicID, $0.glyphGroup, BrowseDestination.books($0.destination)) }
            let tiles = podcasts + music + books
            #expect(tiles.count == 1, "\(section.rawValue) is not one tile")
            #expect(tiles.first?.0 == section.rawValue)
            #expect(tiles.first?.1 == section.group)
            #expect(tiles.first?.2 == BrowseDestination.of(section), "\(section.rawValue) leads elsewhere")
        }
    }

    private static func url(_ n: Int) -> URL { URL(string: "https://covers.test/\(n).jpg")! }

    private static func tile(_ candidates: [BrowseSourceCovers.Candidate], name: String = "Source",
                             problem: String? = nil) -> BrowseSourceTile<MusicRoute> {
        BrowseSourceTile(name: Text(verbatim: name), glyphGroup: .podcasts, mosaicID: "witness",
                         candidates: candidates, problem: problem, destination: .freeJamendo)
    }

    private static func height(_ view: some View, at size: DynamicTypeSize) -> CGFloat {
        UIHostingController(rootView: view.frame(width: 150).environment(\.dynamicTypeSize, size))
            .sizeThatFits(in: CGSize(width: 150, height: CGFloat.greatestFiniteMagnitude)).height
    }

    @Test("the tile of a source is the mosaic of the lists with its name and its reason, and the name stops growing where it would break inside a word")
    func theTileIsTheMosaic() throws {
        let tile = Self.tile([.cover(Self.url(1)), .cover(nil), .cover(Self.url(2)), .cover(Self.url(3)), .cover(Self.url(4))],
                             problem: "no answer")
        let mosaic = try #require(ViewParts.parts(of: PlaylistArtwork.self, in: tile.card).first, "the tile draws no mosaic")
        #expect(mosaic.playlistID == "witness")
        #expect(mosaic.coverURLs == [Self.url(1), Self.url(2), Self.url(3), Self.url(4)])
        #expect(mosaic.glyph == "waveform.and.mic")
        let words = ViewParts.drawn(in: tile.card) { ($0 as? PlaylistArtwork).map { _ in "mosaic" } ?? ($0 as? String) }
        #expect(words == ["mosaic", "Source", "no answer"])

        let named = Self.tile([], name: "Beliebte Hörspiel-Podcasts")
        #expect(Self.height(named, at: .large) == Self.height(named.card, at: .large), "the link shows something else than the card")
        #expect(Self.height(named.card, at: .accessibility5) > Self.height(named.card, at: .accessibility1),
                "the precondition: without the limit the name grows on")
        #expect(Self.height(named, at: .accessibility5) == Self.height(named, at: .accessibility1))
    }

    /// The mosaic has four fields. Of seven feeds the first, the fourth and
    /// the fifth have no image, so the tile needs three rounds: the first
    /// four, then two more, then the seventh. A feed forgotten between two
    /// rounds would be asked again before the seventh.
    @Test("the images of the feeds are asked by the tile that stands, each feed once, one without an image stays known")
    func theFeedsAreFetched() async {
        let asked = Mutex<[String]>([])
        let staying = Mutex<Bool>(true)
        var tile = Self.tile(["a", "b", "c", "d", "e", "f", "g"].map { .feed($0) })
        tile.imageOf = { feed in
            asked.withLock { $0.append(feed) }
            if TileDwell.stay == nil { staying.withLock { $0 = false } }
            return ["a", "d", "e"].contains(feed) ? nil : URL(string: "https://covers.test/\(feed).jpg")
        }
        let shown = ViewWindow(tile.frame(width: 150), size: CGSize(width: 390, height: 600))
        defer { shown.close() }
        await eventually("the seventh feed is asked") { asked.withLock { $0.contains("g") } }
        #expect(asked.withLock { $0.sorted() } == ["a", "b", "c", "d", "e", "f", "g"])
        #expect(staying.withLock { $0 }, "a feed is asked for a tile that only passes by")
    }
}
#endif
