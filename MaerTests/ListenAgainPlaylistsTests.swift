// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Every heard playlist of music stands in "Listen Again": a server
/// playlist once it has a moment (started, finished or shuffled from its
/// card), an own list whose home is music by the moment this device last
/// heard it. Start, the page behind the row and the car read one row, and
/// "Remove from Listen Again" holds for both kinds.
@MainActor
struct ListenAgainPlaylistsTests {
    private static func progress(_ fraction: Double, finished: Bool = false, at ms: Double) -> BookProgress {
        BookProgress(fraction: fraction, isFinished: finished, lastUpdate: ms)
    }

    private static func kinds(_ id: String) -> RecentlyPlayedRow.MusicKind? {
        id.hasPrefix("pl:") ? .playlist : id.hasPrefix("al:") ? .album : nil
    }

    @Test("an own list stands by its moment between an album and a station")
    func anOwnListByItsMoment() {
        let row = RecentlyPlayedRow.merged(albums: ["al:1"], albumTimes: ["al:1": 300], continued: [],
                                           stations: ["st:1"], stationTimes: ["st:1": 100],
                                           ownLists: ["list-a": 200], limit: 12)
        #expect(row == [.album(id: "al:1"), .ownList(id: "list-a"), .station(id: "st:1")])
    }

    @Test("only own lists whose home is music and that were heard stand; a list gone from the store does not")
    func onlyHeardMusicLists() {
        let lists: [(id: String, home: PlaylistHome)] = [("music-heard", .music), ("music-never", .music),
                                                         ("start-heard", .start), ("podcasts-heard", .podcasts)]
        let plays = ["music-heard": 2_000_000.0, "start-heard": 2_000_000, "podcasts-heard": 2_000_000,
                     "gone": 2_000_000]
        #expect(RecentlyPlayedRow.ownListTimes(lists, plays: plays, hidden: [:]) == ["music-heard": 2_000])
    }

    @Test("Remove from Listen Again holds for an own list until it is heard again")
    func removingAnOwnList() {
        let lists: [(id: String, home: PlaylistHome)] = [("a", .music)]
        let hidden = ContinueHidden.hiding(id: "a", lastUpdate: 2_000_000, in: [:])
        #expect(RecentlyPlayedRow.ownListTimes(lists, plays: ["a": 2_000_000], hidden: hidden).isEmpty)
        #expect(RecentlyPlayedRow.ownListTimes(lists, plays: ["a": 3_000_000], hidden: hidden) == ["a": 3_000])
    }

    @Test("a server playlist with a moment is a candidate, started, finished or shuffled; a finished album is not")
    func serverPlaylistCandidates() {
        let progress = ["pl:finished": Self.progress(1, finished: true, at: 5_000_000),
                        "pl:started": Self.progress(0.4, at: 4_000_000),
                        "al:finished": Self.progress(1, finished: true, at: 5_000_000),
                        "al:started": Self.progress(0.4, at: 4_000_000)]
        let candidates = RecentlyPlayedRow.musicCandidates(progress: progress, kind: Self.kinds,
                                                           plays: ["pl:shuffled": 6_000_000], hidden: [:])
        #expect(Set(candidates) == ["pl:finished", "pl:started", "al:started", "pl:shuffled"])
    }

    @Test("Remove from Listen Again holds for a server playlist until a newer moment")
    func removingAServerPlaylist() {
        let progress = ["pl:1": Self.progress(1, finished: true, at: 5_000_000)]
        let hidden = ContinueHidden.hiding(id: "pl:1", lastUpdate: 5_000_000, in: [:])
        #expect(RecentlyPlayedRow.musicCandidates(progress: progress, kind: Self.kinds, plays: [:], hidden: hidden).isEmpty)
        #expect(RecentlyPlayedRow.musicCandidates(progress: progress, kind: Self.kinds, plays: ["pl:1": 6_000_000],
                                                  hidden: hidden) == ["pl:1"])
    }

    @Test("the moments keep the newest fifty, and hearing a list again replaces its moment")
    func theMomentsKeepTheNewest() {
        var moments: [String: Double] = [:]
        for index in 0..<60 { moments = PlaylistPlays.noting("l\(index)", atMs: Double(index + 1), in: moments) }
        #expect(moments.count == PlaylistPlays.keep)
        #expect(moments["l0"] == nil && moments["l59"] == 60)
        moments = PlaylistPlays.noting("l59", atMs: 100, in: moments)
        #expect(moments["l59"] == 100 && moments.count == PlaylistPlays.keep)
    }

    @Test("a stored form this build does not know, or a broken one, reads as none and touches no list; the next moment goes over the broken one, not over the other form")
    func anUnknownStoredFormReadsAsNone() throws {
        let suite = "playlist-plays-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for raw: Any in [["a", "b"], "kaputt", ["a": "morgen"], Data([0, 1]), ["v": 2, "moments": ["a": 1]]] {
            defaults.set(raw, forKey: AppStorageKeys.playlistPlays)
            #expect(PlaylistPlaysStore.moments(defaults: defaults).isEmpty, "\(raw) was read as moments")
        }
        #expect(PlaylistPlays.decoded(["a": 1_000.0, "b": "x"]) == ["a": 1_000], "a valid entry beside a broken one is lost")
        PlaylistPlaysStore.note("a", atMs: 2_000, defaults: defaults)
        let kept = defaults.dictionary(forKey: AppStorageKeys.playlistPlays)
        #expect(kept?["v"] as? Int == 2 && kept?["moments"] as? [String: Int] == ["a": 1],
                "the moments of a later build are gone")
        defaults.set("kaputt", forKey: AppStorageKeys.playlistPlays)
        PlaylistPlaysStore.note("a", atMs: 2_000, defaults: defaults)
        #expect(PlaylistPlaysStore.moments(defaults: defaults) == ["a": 2_000])
    }

    /// A catalogue id plays from itself, without a server.
    private func startableList(in store: MaerPlaylists) throws -> MaerPlaylists.Playlist {
        let list = store.create(name: "Abends")
        _ = store.add(itemId: "jam:1", to: list.id)
        return try #require(store.playlist(id: list.id))
    }

    @Test("starting an own list notes its moment on this device", .ownStores)
    func startingAListNotesItsMoment() async throws {
        let store = MaerPlaylists(database: OwnDatabase.make())
        let current = try startableList(in: store)
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        let since = Date().timeIntervalSince1970 * 1000
        let started = await RoutinePlayback.start(current, in: store, on: coordinator)
        try #require(started, "the list did not start: the case measures nothing")
        let moment = try #require(PlaylistPlaysStore.moments()[current.id], "no moment for the list")
        #expect(moment >= since)
    }

    @Test("a shuffle from the card notes the playlist's moment, a server's and an own list's; one that draws nothing notes none", .ownStores)
    func shufflingFromTheCardNotes() async throws {
        let id = UUID().uuidString
        let playlist = MusicPlaylist(id: id, itemId: "sub:playlist:\(id)", name: "Mix", songCount: 1, duration: nil, changedAt: nil)
        let song = LibraryItem(id: "sub:song:1", media: nil, addedAt: nil)
        for nothing in [ShufflePool.empty, .unavailable] {
            _ = await PlaylistCardSource.server(playlist, serverPool: { _ in nothing }).shuffleDraw()
        }
        #expect(PlaylistPlaysStore.moments().isEmpty, "a shuffle that drew nothing counts as heard")
        var asked: [String] = []
        let drawn = await PlaylistCardSource.server(playlist, serverPool: { asked.append($0); return .songs([song]) }).shuffleDraw()
        #expect(asked == [playlist.itemId] && drawn.items.map(\.id) == [song.id])
        #expect(Array(PlaylistPlaysStore.moments().keys) == [playlist.itemId])

        let store = MaerPlaylists(database: OwnDatabase.make())
        _ = await PlaylistCardSource.device(store.create(name: "Leer")).shuffleDraw()
        let list = try startableList(in: store)
        #expect(await PlaylistCardSource.device(list).shuffleDraw().items.map(\.id) == ["jam:1"])
        #expect(Set(PlaylistPlaysStore.moments().keys) == [playlist.itemId, list.id])
    }

}
#endif
