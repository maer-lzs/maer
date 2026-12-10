// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The rules that make one list out of two music servers: a zipper with an
/// offset per source, recency on one clock or rank by rank, a shuffle pool
/// with fill-up, and genres, the one thing merged by name.
struct MusicMergeTests {
    typealias S = MusicMerge.Stream<String>

    static func streams(_ lists: [[String]], exhausted: Bool = true) -> [S] {
        lists.map { S(buffer: $0, offset: $0.count, exhausted: exhausted) }
    }

    // MARK: Zipper

    @Test("zipper by name: both sources in one order, no merging")
    func zipperByName() {
        var s = Self.streams([["Abba", "Cure", "Eno"], ["Björk", "Cure", "Dylan"]])
        let page = MusicMerge.take(10, from: &s, inOrder: MusicMerge.nameOrder)
        #expect(page.items == ["Abba", "Björk", "Cure", "Cure", "Dylan", "Eno"],
                "gleiche Namen bleiben zwei Eintraege, die erste Quelle zuerst")
        #expect(page.needs.isEmpty)
    }

    @Test("an empty buffer of a source not yet exhausted halts the page")
    func anEmptyBufferWaits() {
        var s = [S(buffer: ["Abba", "Cure"], offset: 2, exhausted: false), S(buffer: ["Björk"], offset: 1, exhausted: false)]
        let page = MusicMerge.take(10, from: &s, inOrder: MusicMerge.nameOrder)
        #expect(page.items == ["Abba", "Björk"], "nach Björk koennte die zweite Quelle vor Cure liegen")
        #expect(page.needs == [1])
        #expect(s[0].buffer == ["Cure"], "was nicht ausgegeben ist, bleibt im Puffer")
    }

    @Test("paging with an offset per source: every source is asked at its own position")
    func pagingWithAnOffsetPerSource() async {
        let a = (1...7).map { String(format: "a%02d", $0) }
        let b = (1...3).map { String(format: "b%02d", $0) }
        var asked: [(Int, Int)] = []
        var s = [S(), S()]
        func fetch(_ source: Int, _ offset: Int, _ size: Int) async throws -> MusicPage<String> {
            asked.append((source, offset))
            let list = source == 0 ? a : b
            return MusicPage(Array(list.dropFirst(offset).prefix(size)))
        }
        let first = await MusicMerge.page(4, streams: &s, inOrder: <, fetch: fetch)
        let second = await MusicMerge.page(4, streams: &s, inOrder: <, fetch: fetch)
        let third = await MusicMerge.page(4, streams: &s, inOrder: <, fetch: fetch)
        #expect(first.items == ["a01", "a02", "a03", "a04"])
        #expect(second.items == ["a05", "a06", "a07", "b01"])
        #expect(third.items == ["b02", "b03"])
        #expect((first.items + second.items + third.items).count == 10, "nichts doppelt, nichts verloren")
        #expect(asked.map(\.0) == [0, 1, 0], "b wird nur einmal gefragt, a an seinem eigenen Versatz nach")
        #expect(asked.map(\.1) == [0, 0, 4])
    }

    @Test("if one source fails, the other keeps paging, and the failure is reported")
    func aFailingSourceStopsOnlyItself() async {
        struct Down: Error {}
        var s = [S(), S()]
        let page = await MusicMerge.page(3, streams: &s, inOrder: <) { source, offset, size in
            if source == 1 { throw Down() }
            return MusicPage(Array(["x1", "x2", "x3", "x4"].dropFirst(offset).prefix(size)))
        }
        #expect(page.items == ["x1", "x2", "x3"])
        #expect(page.failed == [1])
    }

    @Test("name order: without a name to the end, numbers as people read them")
    func nameOrder() {
        #expect(MusicMerge.nameOrder("Track 2", "Track 10"))
        #expect(MusicMerge.nameOrder("a", nil))
        #expect(!MusicMerge.nameOrder(nil, "a"))
        #expect(!MusicMerge.nameOrder(nil, nil))
    }

    // MARK: Recency

    struct Album: Equatable { let id: String; let played: Double? }

    @Test("recently played: a clock, when every album carries its time")
    func oneClock() {
        let a = [Album(id: "a1", played: 50), Album(id: "a2", played: 10)]
        let b = [Album(id: "b1", played: 40), Album(id: "b2", played: 30)]
        #expect(MusicMerge.order([a, b], stamp: \.played) == .clock)
        #expect(MusicMerge.byRecency([a, b], stamp: \.played).map(\.id) == ["a1", "b1", "b2", "a2"])
    }

    @Test("if one side lacks the clock, then rank by rank, decided on the data")
    func rankByRankWithoutAClock() {
        let a = [Album(id: "a1", played: 50), Album(id: "a2", played: 10), Album(id: "a3", played: 5)]
        let b = [Album(id: "b1", played: nil)]
        #expect(MusicMerge.order([a, b], stamp: \.played) == .rankByRank)
        #expect(MusicMerge.byRecency([a, b], stamp: \.played).map(\.id) == ["a1", "b1", "a2", "a3"],
                "der Rest der laengeren Liste in ihrer eigenen Ordnung")
        // Every list has SOME moment, one item has none: still no clock. A
        // list sorted on a clock it only partly has would put that item last.
        let partial = [Album(id: "c1", played: 40), Album(id: "c2", played: nil)]
        #expect(MusicMerge.order([a, partial], stamp: \.played) == .rankByRank)
        #expect(MusicMerge.byRecency([a, partial], stamp: \.played).map(\.id) == ["a1", "c1", "a2", "c2", "a3"])
    }

    @Test("equal times keep the order of the source")
    func equalMomentsKeepSourceOrder() {
        let a = [Album(id: "a1", played: 7)]
        let b = [Album(id: "b1", played: 7)]
        #expect(MusicMerge.byRecency([a, b], stamp: \.played).map(\.id) == ["a1", "b1"])
        #expect(MusicMerge.byRecency([b, a], stamp: \.played).map(\.id) == ["b1", "a1"])
    }

    // MARK: Shuffle

    @Test("random: equal shares, and what one source does not fill, the other fills")
    func sharedPoolFills() {
        var rng = SystemRandomNumberGenerator()
        let big = (1...100).map { "a\($0)" }
        let small = ["b1", "b2", "b3"]
        let even = MusicMerge.sharedPool([big, (1...100).map { "b\($0)" }], limit: 10, using: &rng)
        #expect(even.count == 10 && even.filter { $0.hasPrefix("a") }.count == 5)
        let filled = MusicMerge.sharedPool([big, small], limit: 10, using: &rng)
        #expect(filled.count == 10, "die kleine Bibliothek laesst keine halbe Liste")
        #expect(Set(filled.filter { $0.hasPrefix("b") }) == Set(small))
        let odd = MusicMerge.sharedPool([big, big.map { "c" + $0 }], limit: 5, using: &rng)
        #expect(odd.count == 5)
        let empty = MusicMerge.sharedPool([[String](), small], limit: 10, using: &rng)
        #expect(Set(empty) == Set(small), "eine leere Quelle nimmt nichts weg")
    }

    // MARK: Genres

    static func g(_ name: String, songs: Int? = nil, albums: Int? = nil) -> MusicGenre {
        MusicGenre(name: name, songCount: songs, albumCount: albums)
    }

    @Test("genres: a name both know appears once; numbers added where both count")
    func genresMergeByName() {
        // (server A, server B) -> one line per key, in order of first appearance.
        let merged = MusicMerge.genres([
            (source: 0, genres: [Self.g("Jazz", songs: 10, albums: 2), Self.g("Rock", songs: 5, albums: 1),
                                 Self.g("Ambient", songs: 3, albums: 1)]),
            (source: 1, genres: [Self.g(" jazz ", songs: 4, albums: 1), Self.g("ROCK"), Self.g("Folk", songs: 7)]),
        ])
        let rows = merged.genres.map { "\($0.name) \($0.songCount.map(String.init) ?? "?") \($0.albumCount.map(String.init) ?? "?")" }
        #expect(rows == ["Jazz 14 3", "Rock ? ?", "Ambient 3 1", "Folk 7 ?"],
                "beide zaehlen: Summe; einer zaehlt nicht: unbekannt; nur einer hat es: seine Zahl")
        #expect(merged.spellings.names["jazz"] == [0: "Jazz", 1: " jazz "], "jeder Server behaelt seine Schreibung")
        #expect(merged.spellings.names["folk"] == [1: "Folk"])
        #expect(MusicMerge.genreKey("  Hip-Hop\n") == "hip-hop")
    }

    @Test("genre page: every server in its own spelling, a server without the genre not at all")
    func genreSpellingsPerSource() {
        let merged = MusicMerge.genres([
            (source: 0, genres: [Self.g("Jazz"), Self.g("Rock")]),
            (source: 1, genres: [Self.g(" jazz ")]),
        ])
        let s = merged.spellings
        #expect(s.name(for: "Jazz", source: 0) == "Jazz")
        #expect(s.name(for: "Jazz", source: 1) == " jazz ")
        #expect(s.name(for: "Rock", source: 1) == nil, "Server B kennt Rock nicht und wird nicht gefragt")
        #expect(s.name(for: "Klassik", source: 1) == "Klassik", "ein Genre aus keiner Liste wird ueberall gefragt, wie es kam")
        // A source whose list failed lacks nothing: it is asked with the name.
        let oneFailed = MusicMerge.genres([(source: 0, genres: [Self.g("Rock")])]).spellings
        #expect(oneFailed.name(for: "Rock", source: 1) == "Rock")
        #expect(oneFailed.name(for: "Rock", source: 0) == "Rock")
    }

    @Test("genres: an empty name is no row")
    func emptyGenreNameIsNoRow() {
        let merged = MusicMerge.genres([(source: 0, genres: [Self.g("  ")]), (source: 1, genres: [Self.g("Pop")])])
        #expect(merged.genres.map(\.name) == ["Pop"])
    }

    // MARK: One source

    @Test("with ONE list every rule returns it unchanged")
    func oneListIsUnchanged() async {
        let list = ["z", "a", "m"]
        var s = [S(buffer: list, offset: 3, exhausted: true)]
        #expect(MusicMerge.take(10, from: &s, inOrder: MusicMerge.nameOrder).items == list,
                "die Ordnung des Servers bleibt, auch wenn sie nicht nach Namen ist")
        let albums = [Album(id: "x", played: 1), Album(id: "y", played: 9)]
        #expect(MusicMerge.byRecency([albums], stamp: \.played) == albums)
        #expect(MusicMerge.rankByRank([list]) == list)
        var rng = SystemRandomNumberGenerator()
        #expect(MusicMerge.sharedPool([list], limit: 10, using: &rng) == list,
                "eine Quelle wird nicht neu gemischt, sie kommt schon zufaellig")
        let genres = [Self.g(" Jazz", songs: 1), Self.g("jazz"), Self.g("")]
        #expect(MusicMerge.genres([(source: 0, genres: genres)]).genres == genres,
                "eine Quelle: nichts getrimmt, nichts zusammengelegt, nichts entfernt")
    }

    @Test("a page that lost an entry for want of an id is no end, and the next asks behind what came")
    func aShortenedPageIsNoEnd() async {
        var asked: [Int] = []
        var s = [S()]
        // Four came, one of them without an id; then the last two.
        func fetch(_ source: Int, _ offset: Int, _ size: Int) async throws -> MusicPage<String> {
            asked.append(offset)
            if offset == 0 { return MusicPage(items: ["a1", "a2", "a4"], received: 4) }
            return MusicPage(["a5", "a6"])
        }
        let first = await MusicMerge.page(4, streams: &s, inOrder: <, fetch: fetch)
        _ = await MusicMerge.page(4, streams: &s, inOrder: <, fetch: fetch)
        #expect(first.items == ["a1", "a2", "a4", "a5"], "the source counted as ended at a page that lost an entry")
        #expect(asked == [0, 4], "the next page started inside the last one: \(asked)")
    }

    @Test("Fence: no list of music pages ends or moves on by what stayed", .needsTheSources)
    func pagesEndAtWhatCame() throws {
        let merge = try FetchAnswerTests.squeezedSource("Sources/Models/MusicMerge.swift")
        let grid = try FetchAnswerTests.squeezedSource("Sources/Views/Music/MusicViewModel.swift")
        let songs = try FetchAnswerTests.squeezedSource("Sources/Views/Music/MusicLibraryPages.swift")
        let byWhatStayed = [
            ("MusicMerge", merge.contains("offset += next.items.count") || merge.contains("next.items.count < size")),
            ("MusicViewModel", grid.contains("offset += next.count") || grid.contains("lastCount = next.count")),
            ("MusicLibraryPages", songs.contains("if next.count < pageSize")),
        ].filter(\.1).map(\.0)
        #expect(byWhatStayed.isEmpty, "lists that end or move on by what stayed: \(byWhatStayed)")
    }
}
#endif
