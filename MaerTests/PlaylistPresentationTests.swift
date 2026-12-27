// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// The pure playlist-card presentation rules.
struct PlaylistPresentationTests {
    @Test("mosaic tile count degrades gracefully 0…4+")
    func mosaicTiles() {
        #expect(PlaylistPresentation.mosaicTileCount(0) == 0)
        #expect(PlaylistPresentation.mosaicTileCount(1) == 1)
        #expect(PlaylistPresentation.mosaicTileCount(2) == 2)
        #expect(PlaylistPresentation.mosaicTileCount(3) == 3)
        #expect(PlaylistPresentation.mosaicTileCount(4) == 4)
        #expect(PlaylistPresentation.mosaicTileCount(9) == 4)   // caps at the square of four
        #expect(PlaylistPresentation.mosaicTileCount(-3) == 0)
    }

    /// Every mosaic by one rule: folders, lists of both worlds, the sources
    /// of the Browse page. The first cover keeps the bottom, whose colour
    /// the card below it takes.
    @Test("one cover fills the square, two share it one above the other, three stay as they were, four stand as a grid")
    @MainActor func everyCountFillsTheSquare() async throws {
        let red = try await ViewPicture.cover(.red), blue = try await ViewPicture.cover(.blue), green = try await ViewPicture.cover(.green)
        let white = try await ViewPicture.cover(.white)
        func artwork(_ covers: [URL]) throws -> ViewPicture {
            try ViewPicture(PlaylistArtwork(playlistID: "x", coverURLs: covers, cornerRadius: 0), width: 200, height: 200)
        }
        let one = try artwork([red])
        for (x, y) in [(5, 5), (195, 5), (100, 100), (5, 195), (195, 195)] {
            #expect(one[x, y].red > 200 && one[x, y].blue < 60, "one cover leaves \(x), \(y) to something else")
        }
        // The two small squares over the big one, the first cover in it.
        let three = try artwork([red, blue, green])
        #expect(three[50, 50].blue > 200 && three[150, 50].green > 100 && three[150, 50].red < 60)
        #expect(three[50, 150].red > 200 && three[150, 150].red > 200)
        let two = try artwork([red, blue])
        for x in [5, 50, 150, 195] {
            #expect(two[x, 5].blue > 200 && two[x, 95].blue > 200 && two[x, 50].red < 60, "the upper half is not the second cover at \(x)")
            #expect(two[x, 105].red > 200 && two[x, 195].red > 200 && two[x, 150].blue < 60, "the lower half is not the first cover at \(x)")
        }
        // The three before a fourth came keep their places, the fourth
        // takes the half of the wide one.
        for covers in [[red, blue, green, white], [red, blue, green, white, blue]] {
            let four = try artwork(covers)
            #expect(four[50, 50].blue > 200 && four[150, 50].green > 100 && four[150, 50].red < 60)
            #expect(four[50, 150].red > 200 && four[50, 150].blue < 60)
            #expect(min(four[150, 150].red, four[150, 150].green, four[150, 150].blue) > 200, "the fourth cover is missing")
        }
    }

    /// The pictures of the car are drawn, not laid out: the same fields.
    @Test("the car draws the mosaic the app shows", arguments: [1, 2, 3, 4])
    @MainActor func theCarDrawsTheSameMosaic(count: Int) async throws {
        let colours = [UIColor.red, .blue, .green, .white].prefix(count)
        var addresses: [URL] = []
        for colour in colours { addresses.append(try await ViewPicture.cover(colour)) }
        let app = try ViewPicture(PlaylistArtwork(playlistID: "x", coverURLs: addresses, cornerRadius: 0), width: 200, height: 200)
        let covers = colours.map { colour in
            UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
                colour.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            }
        }
        let picture = try #require(CarPlaySceneDelegate.mosaicPicture(of: covers))
        let car = try ViewPicture(Image(uiImage: picture).resizable(), width: 200, height: 200)
        for (x, y) in [(50, 50), (150, 50), (50, 150), (150, 150)] {
            #expect(car[x, y].distance(to: app[x, y]) < 60, "the car shows something else at \(x), \(y)")
        }
        #expect(CarPlaySceneDelegate.mosaicPicture(of: []) == nil)
    }

    /// A cover known by its address but not there yet, or never to come,
    /// keeps its field in the tint, so the mosaic does not jump as covers
    /// land; no other field is empty.
    @Test("a cover that is not there yet keeps its own field empty and no other", arguments: [1, 2, 3, 4])
    @MainActor func onlyAMissingPictureLeavesAField(count: Int) async throws {
        let red = try await ViewPicture.cover(.red)
        let missing = try #require(URL(string: "https://covers.example/missing-\(UUID().uuidString).png"))
        func fields(_ covers: [URL]) throws -> [Bool] {
            let drawn = try ViewPicture(PlaylistArtwork(playlistID: "x", coverURLs: covers, cornerRadius: 0), width: 200, height: 200)
            return [(50, 50), (150, 50), (50, 150), (150, 150)].map { drawn[$0.0, $0.1].red > 200 && drawn[$0.0, $0.1].blue < 60 }
        }
        #expect(try fields(Array(repeating: red, count: count)) == [true, true, true, true], "a field stays empty although no picture is missing")
        // The first cover is the missing one: the whole square, the lower
        // half, or the lower left quarter.
        let empty = [1: [false, false, false, false], 2: [true, true, false, false],
                     3: [true, true, false, false], 4: [true, true, false, true]]
        #expect(try fields([missing] + Array(repeating: red, count: count - 1)) == empty[count])
    }

    @Test("duration text: the one form of a time, H:MM:SS at an hour or more, else M:SS")
    func duration() {
        #expect(PlaylistPresentation.durationText(seconds: 4320) == "1:12:00")   // 1h12m
        #expect(PlaylistPresentation.durationText(seconds: 600) == "10:00")
        #expect(PlaylistPresentation.durationText(seconds: 225) == "3:45")
        #expect(PlaylistPresentation.durationText(seconds: 0) == "0:00")
    }

    @Test("changed timestamp parses ISO-8601 (with and without fractional seconds)")
    func changed() {
        #expect(PlaylistPresentation.changedDate("2026-07-20T10:00:00Z") != nil)
        #expect(PlaylistPresentation.changedDate("2026-07-20T10:00:00.123Z") != nil)
        #expect(PlaylistPresentation.changedDate(nil) == nil)
        #expect(PlaylistPresentation.changedDate("not a date") == nil)
    }

    @Test("sort: newest changed first, undated last, stable")
    func sort() {
        struct P { let name: String; let changed: String? }
        let input = [
            P(name: "old", changed: "2026-07-18T10:00:00Z"),
            P(name: "none", changed: nil),
            P(name: "new", changed: "2026-07-20T10:00:00Z"),
            P(name: "mid", changed: "2026-07-19T10:00:00Z"),
        ]
        let sorted = PlaylistPresentation.sortedByChanged(input) {
            PlaylistPresentation.changedDate($0.changed)
        }
        #expect(sorted.map(\.name) == ["new", "mid", "old", "none"])
    }

    /// A device list and a server list are the same card; the device list
    /// carries the capsule.
    @Test("a device list carries its capsule and its name of the world, its stamp in milliseconds")
    @MainActor
    func onePlaylistRow() {
        let list = MaerPlaylists.Playlist(id: "l1", name: "Test", updatedAt: 1_700_000_000, itemIds: ["lv:1"])
        let device = PlaylistCardSource.device(list)
        #expect(device.placeCapsule != nil)
        #expect(device.changedAtMs == 1_700_000_000_000, "the store keeps seconds, the card speaks ms")
        // A server list may carry a capsule (its server's name), so
        // the card's name hangs on the world, never on the capsule.
        #expect(PlaylistCard.identifier(for: device) == "maer-playlist-l1")
        var serverWithCapsule = device
        serverWithCapsule.isDeviceList = false
        serverWithCapsule.placeCapsule = "Navidrome"
        #expect(PlaylistCard.identifier(for: serverWithCapsule) == "server-playlist-l1")
    }

    /// The card of a device list draws the covers its page draws, asked as
    /// it is drawn: a card built while the music server cannot answer yet
    /// shows the covers on its next build.
    @Test("the card of a device list draws the covers its page draws, asked in every build")
    @MainActor
    func deviceCardAndPageShareTheMosaic() async throws {
        let list = MaerPlaylists.Playlist(id: "l1", name: "Test", updatedAt: 1, itemIds: ["sub:song:1"])
        // Unchecked because the witness and the router's closures it calls
        // run on the main actor.
        final class Answers: @unchecked Sendable { var cover: URL? }
        let answers = Answers()
        var router = ItemRouter.empty
        router.coverURL = { _ in answers.cover }
        let card = PlaylistCardSource.device(list, router: router)
        #expect(card.covers?() == [], "no server answer yet")
        func picture() throws -> ViewPicture {
            try ViewPicture(PlaylistCard(source: card, playerCoordinator: CoordinatorRig.make(provider: MockProvider())))
        }
        let before = try picture()
        let red = try await ViewPicture.cover(.red)
        answers.cover = red
        #expect(card.covers?() == PlaylistCardSource.deviceCovers(list, router: router) && card.covers?() == [red])
        let after = try picture()
        let x = after.width / 2, y = after.width / 4
        #expect(after[x, y].red > 200 && after[x, y].green < 60, "the next draw carries no cover")
        #expect(before[x, y].distance(to: after[x, y]) > 60)
    }

    /// Each cover once, in list order. The card stops at the mosaic's
    /// slots; the page names no bound and gets every cover, as before.
    @Test("the covers of a device list: one each, in order, the card up to the slots, the page all of them")
    @MainActor
    func deviceCoversStopAtTheSlots() {
        let ids = ["sub:song:1", "sub:song:2", "sub:song:3", "sub:song:4", "sub:song:5", "sub:song:6", "sub:song:7"]
        let list = MaerPlaylists.Playlist(id: "l2", name: "Test", updatedAt: 1, itemIds: ids)
        var router = ItemRouter.empty
        // Songs 1 and 2 share an album cover; 5 names none.
        router.coverURL = { id in
            switch id {
            case "sub:song:1", "sub:song:2": URL(string: "https://music.example/a")
            case "sub:song:5": nil
            default: URL(string: "https://music.example/\(id)")
            }
        }
        let every = ["https://music.example/a", "https://music.example/sub:song:3",
                     "https://music.example/sub:song:4", "https://music.example/sub:song:6",
                     "https://music.example/sub:song:7"].compactMap(URL.init(string:))
        #expect(PlaylistCardSource.deviceCovers(list, router: router, limit: .max) == every, "the page: every cover once, in order")
        #expect(PlaylistCardSource.deviceCovers(list, router: router) == Array(every.prefix(PlaylistPresentation.mosaicSlots)))
        #expect(PlaylistPresentation.mosaicTileCount(.max) == PlaylistPresentation.mosaicSlots, "the card gathers what the mosaic shows")
    }

    /// A device list of music server songs met nowhere else: the source has
    /// not named their covers, so the card asks for them and draws what was
    /// learned; the page asks the same question when it shows.
    @Test("A device list asks for the covers its source does not name yet, and draws what it learned")
    @MainActor
    func deviceListLearnsItsCovers() async throws {
        let list = MaerPlaylists.Playlist(id: "l-learn", name: "Test", updatedAt: 1,
                                          itemIds: ["sub:song:tr-1", "sub:song:tr-2", "sub:song:tr-1"])
        // Unchecked because the witness and the router's closures it hands
        // over run on the main actor.
        final class Server: @unchecked Sendable {
            var named: [String: String] = [:]
            var asked: [[String]] = []
        }
        let server = Server()
        var router = ItemRouter.empty
        router.coverURL = { id in URL(string: "https://music.example/\(server.named[id] ?? id)") }
        router.learnCovers = { ids in
            server.asked.append(ids)
            server.named = ["sub:song:tr-1": "al-1", "sub:song:tr-2": "al-1"]
            return true
        }
        let card = PlaylistCardSource.device(list, router: router)
        #expect(card.covers?().map(\.lastPathComponent) == ["sub:song:tr-1", "sub:song:tr-2"],
                "before the answer each song asks its own id")
        let loaded = await card.mosaic()
        #expect(server.asked == [list.itemIds], "the card asks once, for the list's entries")
        #expect(loaded.covers.map(\.lastPathComponent) == ["al-1"], "the learned cover, once")
        #expect(card.covers?() == loaded.covers, "the card draws what was learned")
    }

    @Test("realPlaylists keeps only real named playlists (name non-empty and != id), incl. empty ones")
    func realPlaylistsFilter() {
        func pl(_ id: String, _ name: String?, songs: Int? = 0) -> MusicPlaylist {
            MusicPlaylist(id: id, itemId: id, name: name, songCount: songs, duration: nil, changedAt: nil)
        }
        let input = [
            pl("pl-1", "My Mix", songs: 18),          // real, named
            pl("pl-2", "Empty but named", songs: 0),  // real, named, EMPTY → kept
            pl("abc123", "abc123"),                   // junk: name == id
            pl("pl-4", ""),                           // junk: empty name
            pl("pl-5", "   "),                        // junk: whitespace-only name
            pl("pl-6", nil),                          // junk: nil name
        ]
        #expect(PlaylistPresentation.realPlaylists(input).map(\.id) == ["pl-1", "pl-2"])
    }

    // MARK: - Mosaic cover selection: no album twice

    @Test("Regression: per-song cover ids of ONE album collapse to one tile")
    func sameAlbumCollapsesToOneTile() {
        // Navidrome hands every song its own coverArt id (mf-…). Three songs
        // of the same album must yield ONE mosaic tile, never three copies.
        let songs: [(albumKey: String?, coverArt: String?)] = [
            ("al-1", "mf-1"), ("al-1", "mf-2"), ("al-1", "mf-3"),
        ]
        #expect(PlaylistPresentation.mosaicCoverIDs(songs) == ["mf-1"])
    }

    @Test("unique albums fill up to the limit, in playlist order")
    func uniqueAlbumsFill() {
        let songs: [(albumKey: String?, coverArt: String?)] = [
            ("al-1", "c1"), ("al-2", "c2"), ("al-1", "c1b"), ("al-3", "c3"),
            ("al-4", "c4"), ("al-5", "c5"),
        ]
        #expect(PlaylistPresentation.mosaicCoverIDs(songs) == ["c1", "c2", "c3", "c4"])
    }

    @Test("no album key: the cover id itself is the identity; nil covers skip")
    func fallbackKeys() {
        let songs: [(albumKey: String?, coverArt: String?)] = [
            (nil, "c1"), (nil, "c1"), (nil, nil), (nil, "c2"),
        ]
        #expect(PlaylistPresentation.mosaicCoverIDs(songs) == ["c1", "c2"])
    }

    @Test("hard invariant: the selection NEVER contains duplicate album keys")
    func selectionNeverDuplicates() {
        let songs: [(albumKey: String?, coverArt: String?)] =
            (0..<40).map { ("al-\($0 % 3)", "mf-\($0)") }
        let ids = PlaylistPresentation.mosaicCoverIDs(songs)
        #expect(ids.count == Set(ids).count)
        #expect(ids.count == 3)
    }

    /// The white glyph of an empty playlist, on a square of this side.
    @MainActor
    private func glyph(side: CGFloat) throws -> CGRect {
        let picture = try ViewPicture(PlaylistArtwork(playlistID: "x", coverURLs: [], cornerRadius: 0), width: side, height: side)
        return try #require(picture.box { min($0.red, $0.green, $0.blue) > 200 }, "the empty glyph is gone")
    }

    /// The glyph lies over the whole square, never on one field of it.
    @Test("the symbol of an empty playlist sits in the middle of the visible square", arguments: [120, 200, 400])
    @MainActor func theEmptyGlyphIsCentredInTheFrame(_ side: Int) throws {
        let glyph = try glyph(side: CGFloat(side))
        let tolerance = CGFloat(side) * 0.03
        #expect(abs(glyph.midX - CGFloat(side) / 2) <= tolerance && abs(glyph.midY - CGFloat(side) / 2) <= tolerance, "\(glyph) in \(side)")
    }

    /// Like the radio placeholder, not a fixed point size.
    @Test("the symbol of an empty playlist grows with the square, on the card it stays 34 pt")
    @MainActor func theEmptyGlyphScalesWithTheSquare() throws {
        let small = try glyph(side: 200), large = try glyph(side: 400)
        #expect(abs(large.width / small.width - 2) < 0.15, "\(small.width) on 200, \(large.width) on 400")
        #expect(abs(CardMetrics.featuredCardWidth * PlaylistArtwork.glyphShare - 34) < 1, "the card glyph moved off 34 pt")
    }

    @Test("a playlist with a cover shows no symbol over it")
    @MainActor func aCoverCarriesNoGlyph() async throws {
        let picture = try ViewPicture(PlaylistArtwork(playlistID: "x", coverURLs: [try await ViewPicture.cover(.red)], cornerRadius: 0),
                                      width: 200, height: 200)
        #expect(picture.box { min($0.red, $0.green, $0.blue) > 200 } == nil)
    }
}

/// The playlist card's artist line. Most frequent first, folded
/// dedupe keeps the first-seen spelling, ties by appearance, empties drop.
struct PlaylistTopArtistsTests {
    @Test("Frequency ranks; folded spellings merge; first-seen display wins")
    func ranking() {
        let out = PlaylistPresentation.topArtists(
            ["Anna B", "Cari D", "anna b", "Émil", "Emil", "Anna B", "Zed"])
        #expect(out == ["Anna B", "Émil", "Cari D"])
    }

    @Test("Ties keep appearance order; limit applies; empties/nils drop")
    func tiesAndLimit() {
        #expect(PlaylistPresentation.topArtists(["B", "A", nil, " ", "C", "D"], limit: 3)
                == ["B", "A", "C"])
        #expect(PlaylistPresentation.topArtists([]) == [])
        #expect(PlaylistPresentation.topArtists([nil, "  "]).isEmpty)
    }
}
#endif
