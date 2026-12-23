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

    /// Both rows read what the process holds beside the shelf, so the case
    /// asks only for its own three entries.
    @Test("both rows of music date what they stand on alike: the shelf's own listens, a listen here and a shuffle from the card", .ownStores)
    @MainActor func bothRowsAskTheOneRule() {
        AppStorageKeys.subsonicEnabledValue = true
        let run = UUID().uuidString
        let shelved = "sub:album:a-\(run)", here = "sub:album:b-\(run)", shuffled = "sub:playlist:p-\(run)"
        ListeningStore.store(here, entry: [10, (t0 + 200) * 1000], epoch: nil)
        PlaylistPlaysStore.note(shuffled, atMs: (t0 + 300) * 1000)
        let heard = SharedRows.musicHeard(shelf: [album(shelved, lastPlayedMs: (t0 + 90) * 1000), album(here, lastPlayedMs: t0 * 1000),
                                                  album(shuffled, lastPlayedMs: nil)])
        func own(_ entries: [RecentlyPlayedRow.Entry]) -> [String] {
            entries.compactMap { if case .album(let id) = $0, id.hasSuffix(run) { id } else { nil } }
        }
        let newestFirst = [shuffled, here, shelved]
        #expect(own(SharedRows.musicRecentlyPlayed(heard: heard)) == newestFirst, "the music tab dates its row another way")
        #expect(own(SharedRows.listenAgain(albums: heard, continued: [], limit: Int.max).entries) == newestFirst,
                "Listen Again dates its row another way")
    }

}
#endif
