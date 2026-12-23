// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// The music library entries are ONE deck of tiles on both hosts: the
/// search page and the music tab render `CategoryDeckGrid`, the tab has no
/// row list of its own any more, and the same six entries stand on both.
struct CategoryDeckTests {
    private func sourceText(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    @Test("a single tile in the last row takes the full width")
    func aLoneLastTileSpansTheRow() {
        #expect(DeckRows.lastSpansAll(count: 3, columns: 2), "the books tab deck: series, authors, local files")
        #expect(!DeckRows.lastSpansAll(count: 4, columns: 2), "a full last row spans nothing")
        #expect(!DeckRows.lastSpansAll(count: 3, columns: 1), "one column needs no span")
        #expect(DeckRows.lastSpansAll(count: 1, columns: 2), "a deck of one tile takes the row")
        #expect(!DeckRows.lastSpansAll(count: 0, columns: 2))
        #expect(!DeckRows.lastSpansAll(count: 5, columns: 3), "two in a row of three are no single tile")
    }

    /// The deck itself, laid out at the largest size with two columns. A
    /// title of two words needs a second line in half the width and none in
    /// the whole one, so the height tells where the last tile stands.
    @MainActor
    @Test("the deck gives a lone last tile the whole row, and only a lone one")
    func theDeckGivesALoneLastTileTheRow() {
        func height(_ titles: [String]) -> CGFloat {
            let entries = titles.enumerated().map { index, title in
                CategoryDeckEntry(id: "\(index)", title: title, systemImage: "music.note", count: 7) {}
            }
            let deck = CategoryDeckGrid(entries: entries).environment(\.dynamicTypeSize, .xxxLarge)
            return UIHostingController(rootView: deck).sizeThatFits(in: CGSize(width: 390, height: 4_000)).height
        }
        #expect(height(["A", "B", "C", "Listening History"]) > height(["A", "B", "C", "D"]),
                "the precondition: in half the width the long title takes a second line")
        #expect(height(["A", "B", "Listening History"]) == height(["A", "B", "C"]), "the lone last tile stands in half the row")
        #expect(height(["Listening History"]) == height(["A"]), "a deck of one tile leaves half the row empty")
        #expect(height([]) == 0, "an empty deck takes room")
    }

    /// That both hosts draw the one deck from these two rules is a fence
    /// over the tree.
    @MainActor
    @Test("search page and music tab show the same six entries, in the same order and with the same glyphs")
    func bothHostsRenderTheOneDeck() {
        let search = SearchDeckTiles.tiles(scope: .music, counts: SearchDeckCounts())
        let tab = MusicLibraryEntry.all(artists: [], albumCount: 0, playlists: [], playlistCount: 0, downloaded: 0)
        let titles = [String(localized: "Artists"), String(localized: "Albums"), String(localized: "Songs"),
                      String(localized: "Playlists"), String(localized: "Genres"), String(localized: "Downloads list")]
        #expect(search.map(\.title) == titles, "the search deck")
        #expect(tab.map(\.title) == titles, "the music tab")
        #expect(tab.map(\.systemImage) == search.map(\.systemImage))
    }

    /// An entry of the tab leads to its own page and names a number only
    /// where one is known.
    @MainActor
    @Test("each library entry of the music tab leads to its page and counts what is loaded")
    func theTabsEntriesLeadAndCount() {
        let artist = MusicArtist(id: "1", itemId: "sub:1", name: "A", albumCount: nil)
        let list = MusicPlaylist(id: "2", itemId: "sub:2", name: "B", songCount: nil, duration: nil, changedAt: nil)
        let known = MusicLibraryEntry.all(artists: [artist, artist], albumCount: 3, playlists: [list], playlistCount: 5, downloaded: 6)
        #expect(known.map(\.route) == [.artists([artist, artist]), .albums, .songs, .playlists([list]), .genres, .downloaded])
        #expect(known.map(\.count) == [2, 3, nil, 5, nil, 6])
        let empty = MusicLibraryEntry.all(artists: [], albumCount: 0, playlists: [], playlistCount: 0, downloaded: 0)
        #expect(empty.map(\.count) == [nil, nil, nil, 0, nil, 0], "an artist or album count before the library answered")
    }

    /// The identifiers a journey names literally are COMPOSED: the entry
    /// puts `deck-tier-` in front of the tile's identifier.
    /// A text search in the sources therefore does not find them, and a
    /// checker that counts strings takes them for dead. They are not, and
    /// this case holds the promise even when no journey runs. That the deck
    /// hands the handle to its tile is a fence over the tree.
    @MainActor
    @Test("The composed tile identifiers really come into being")
    func theComposedTileIdentifiersExist() {
        let handles = SearchDeckTiles.tiles(scope: .music, counts: SearchDeckCounts()).map { tile in
            CategoryDeckEntry(id: tile.id, title: tile.title, systemImage: tile.systemImage, count: tile.count) {}.handle
        }
        #expect(handles.contains("deck-tier-music-downloaded"), "\(handles)")
        #expect(!handles.contains("deck-tier-music-free-classical"), "the free tile is back")
        let own = CategoryDeckEntry(id: "a", title: "A", systemImage: "guitars", count: nil, accessibilityId: "radio-genre-jazz") {}
        #expect(own.handle == "radio-genre-jazz", "a tile lost the handle it brings")
    }

    @Test("A number is shown only where it is known")
    func countOnlyWhereKnown() {
        let entry = CategoryDeckEntry(id: "songs", title: "Songs", systemImage: "music.note", count: nil) {}
        #expect(entry.count == nil)
        #expect(entry.accessibilityId == nil, "the grid derives the handle from the id")
    }

    /// The search tile carries the short title; VoiceOver says the full one.
    @Test("the search tile is called Hoerbuecher in short and gives VoiceOver the full title", .needsTheSources)
    func theSearchTileSaysTheFullTitle() throws {
        let search = try sourceText("Sources/Views/SearchScreen.swift")
        #expect(search.contains("CategoryTile(title: String(localized: \"Audiobooks\")"))
        #expect(search.contains(".accessibilityLabel(Text(\"Audiobooks and Radio Plays\"))"))
    }

    /// Every tile of a deck in the same size: a long title takes a second
    /// line instead of shrinking (seen at the standard size: "Listening
    /// History" stood smaller than its neighbours).
    @Test("a tile title never shrinks: several words break at the space, next to a single word the count may move under the title", .needsTheSources)
    func aLongTitleWrapsInsteadOfShrinking() throws {
        let data = try Data(contentsOf: SourceTree.root.appendingPathComponent("Sources/Localizable.xcstrings"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(json["strings"] as? [String: [String: Any]])
        func german(_ key: String) throws -> String {
            try #require(((strings[key]?["localizations"] as? [String: Any])?["de"] as? [String: Any])
                .flatMap { $0["stringUnit"] as? [String: Any] }?["value"] as? String, "no German value for \(key)")
        }
        for single in ["Downloaded", try german("Downloaded"), try german("Listening History")] {
            #expect(CategoryTile.titleLines(single) == 1, "the single word \(single) may be hyphenated")
            #expect(CategoryTile.countMayMoveBelow(single), "the count of \(single) stays beside it and squeezes it")
        }
        #expect(CategoryTile.titleLines("Listening History") == 2, "several words do not wrap at the space")
        #expect(!CategoryTile.countMayMoveBelow("Listening History"))
        let tile = SyncContractFenceTests.stripped(try sourceText("Sources/Views/CategoryTile.swift"))
        #expect(!tile.contains("minimumScaleFactor"), "a tile title shrinks again")
        #expect(tile.contains("MeasuredFits {"), "the count does not move by the measured row")
    }
}
#endif
