// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// "Recently Played" in the music tab stands on what "Listen Again" stands
/// on: the server's shelf and the heard server playlists, each dated by its
/// newest listen, the shelf's own and a shuffle from the card among them.
/// An album heard only on the server or another client stands by its time
/// between the catalogue titles, not behind every one of them.
struct MusicRowShelfTimeTests {
    private let t0 = 1_800_000_000.0

    private func album(_ id: String, lastPlayedMs: Double?) -> LibraryItem {
        LibraryItem(id: id, media: nil, addedAt: nil, lastPlayedAt: lastPlayedMs)
    }

    @Test("an album the shelf alone dates stands by its time between the catalogue titles")
    func aShelfDatedAlbumStandsByItsTime() {
        let shelf = [album("sub:album:a", lastPlayedMs: (t0 + 60) * 1000)]
        let times = RecentlyPlayedRow.shelfMoments(shelf, server: [:], positions: [:], plays: [:])
        #expect(times == ["sub:album:a": t0 + 60], "the shelf's own listen dates no album")
        let row = RecentlyPlayedRow.merged(albums: shelf.map(\.id), albumTimes: times,
                                           continued: [], stations: [], stationTimes: [:],
                                           catalog: ["jam:1", "jam:2"],
                                           catalogTimes: ["jam:1": t0 + 120, "jam:2": t0], limit: 10)
        #expect(row == [.catalogTrack(id: "jam:1"), .album(id: "sub:album:a"), .catalogTrack(id: "jam:2")],
                "an album heard elsewhere falls behind every catalogue title")
    }

    @Test("the newest of the server's progress, this device's listen, the shelf's own and a shuffle counts")
    func theNewestListenCounts() {
        let server = ["sub:album:a": BookProgress(fraction: 0.5, isFinished: false, lastUpdate: t0 * 1000),
                      "sub:album:b": BookProgress(fraction: 0.5, isFinished: false, lastUpdate: t0 * 1000)]
        let shelf = [album("sub:album:a", lastPlayedMs: (t0 + 90) * 1000),
                     album("sub:album:b", lastPlayedMs: (t0 + 30) * 1000),
                     album("sub:playlist:p", lastPlayedMs: nil)]
        let times = RecentlyPlayedRow.shelfMoments(shelf, server: server,
                                                   positions: ["sub:album:b": [10, (t0 + 200) * 1000]],
                                                   plays: ["sub:playlist:p": (t0 + 300) * 1000, "sub:album:x": (t0 + 400) * 1000])
        #expect(times["sub:album:a"] == t0 + 90, "a newer listen of the shelf loses to the server's older progress")
        #expect(times["sub:album:b"] == t0 + 200, "a newer listen on this device loses to the shelf")
        #expect(times["sub:playlist:p"] == t0 + 300, "a shuffle from the card dates no playlist")
        #expect(times["sub:album:x"] == nil, "a moment of an entry the row does not hold dates it")
    }

    @Test("a heard server playlist stands in the music row by its time")
    func aHeardPlaylistStandsInTheRow() {
        let heard = LateMusicValues.merged(shelf: [album("sub:album:a", lastPlayedMs: (t0 + 60) * 1000)],
                                           started: [album("sub:playlist:p", lastPlayedMs: nil),
                                                     album("sub:album:a", lastPlayedMs: nil)])
        #expect(heard.map(\.id) == ["sub:album:a", "sub:playlist:p"], "the shelf, then what it lacks, once")
        let times = RecentlyPlayedRow.shelfMoments(heard, server: [:], positions: [:],
                                                   plays: ["sub:playlist:p": (t0 + 180) * 1000])
        let row = RecentlyPlayedRow.merged(albums: heard.map(\.id), albumTimes: times,
                                           continued: [], stations: [], stationTimes: [:],
                                           catalog: ["jam:1"], catalogTimes: ["jam:1": t0 + 120], limit: 10)
        #expect(row == [.album(id: "sub:playlist:p"), .catalogTrack(id: "jam:1"), .album(id: "sub:album:a")],
                "a playlist shuffled from its card does not stand by its moment")
    }

    @Test("an album no time names keeps the server's order behind the dated entries")
    func anUndatedAlbumKeepsTheServerOrder() {
        let shelf = [album("sub:album:c", lastPlayedMs: nil), album("sub:album:d", lastPlayedMs: 0)]
        let times = RecentlyPlayedRow.shelfMoments(shelf, server: [:], positions: [:], plays: [:])
        #expect(times.isEmpty, "a missing or zero listen is no time")
        let row = RecentlyPlayedRow.merged(albums: shelf.map(\.id), albumTimes: times,
                                           continued: [], stations: [], stationTimes: [:],
                                           catalog: ["jam:1"], catalogTimes: ["jam:1": t0], limit: 10)
        #expect(row == [.catalogTrack(id: "jam:1"), .album(id: "sub:album:c"), .album(id: "sub:album:d")])
    }

    @Test("the shelf of recently played stays the server's own question")
    func theShelfIsAskedOfTheServer() {
        #expect(JellyfinProvider.shelfSort(for: .recent) == ("DatePlayed", "Descending"))
        #expect(SubsonicProvider.albumListType(for: .recent) == "recent")
    }

    @Test("both rows of music date what they stand on by the one rule", .needsTheSources)
    func bothRowsAskTheOneRule() throws {
        let rows = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/SharedRows.swift"))
        #expect(rows.components(separatedBy: "RecentlyPlayedRow.shelfMoments(").count - 1 == 2,
                "Recently Played and Listen Again do not both ask the rule")
        #expect(!rows.contains("RecentlyPlayedRow.albumMoments("), "a row dates the shelf without its own listens")
        #expect(!rows.contains("RecentlyPlayedRow.shelfTimes("), "a row adds the shelf's listens by hand")
    }

    @Test("the music tab and the car stand on the one source of heard music", .needsTheSources)
    func theRowsStandOnOneSource() throws {
        let rows = try FetchAnswerTests.squeezedSource("Sources/ViewModels/SharedRows.swift")
        #expect(rows.contains("static func musicHeard(shelf: [LibraryItem]) -> [LibraryItem]")
                && rows.contains("LateMusicValues.merged(shelf: shelf, started: LateMusicValues.shared.recentAlbums)"),
                "there is no one source of the albums and playlists heard")
        let tab = try FetchAnswerTests.squeezedSource("Sources/Views/Music/MusicView.swift")
        #expect(tab.contains("SharedRows.musicHeard(shelf: vm.recent)"), "the music tab stands on its shelf alone")
        #expect(!tab.contains("vm.recent.first(where: { $0.id == id })"),
                "a tile of the row looks for a playlist on the shelf, where it never stands")
        let car = try FetchAnswerTests.squeezedSource("Sources/CarPlay/CarPlaySceneDelegate.swift")
        #expect(car.components(separatedBy: "SharedRows.musicHeard(shelf:").count - 1 == 2,
                "the car's rows do not stand on the one source")
        #expect(!car.contains("LateMusicValues.merged("), "the car merges the heard music by hand")
    }

    /// The row reads what Start resolves late; the tab draws again when it
    /// lands, as Start does, not only when its own shelf changes.
    @Test("the music tab draws again when Start resolves heard music late", .needsTheSources)
    func theTabFollowsTheLateValues() throws {
        let tab = try FetchAnswerTests.squeezedSource("Sources/Views/Music/MusicView.swift")
        #expect(tab.contains("@ObservedObject private var lateMusic = LateMusicValues.shared"),
                "the music tab reads the late values without observing them")
    }
}
#endif
