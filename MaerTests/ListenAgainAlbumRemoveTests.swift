// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// "Remove from Listen Again" for an album of the server's shelf: the mark
/// lies on the device and holds until a newer listen, here or, where the
/// shelf names it, on another client.
struct ListenAgainAlbumRemoveTests {
    private let t0 = 1_800_000_000.0

    private func album(_ id: String, lastPlayedMs: Double?) -> LibraryItem {
        LibraryItem(id: id, media: nil, addedAt: nil, lastPlayedAt: lastPlayedMs)
    }

    @Test("Jellyfin's shelf names when the album was last played, from UserData")
    func jellyfinNamesTheListen() {
        let userData = JFUserData(isFavorite: nil, playCount: 3, playbackPositionTicks: nil, played: true,
                                  lastPlayedDate: "2027-01-15T10:00:00.0000000Z")
        let item = JFItem(id: "a1", name: "Album", type: "MusicAlbum", collectionType: nil, runTimeTicks: nil, indexNumber: nil,
                          productionYear: nil, genres: nil, album: nil, albumId: nil, albumArtist: nil, artists: nil,
                          overview: nil, dateCreated: nil, childCount: nil, userData: userData, playlistItemId: nil, parentId: nil)
        let mapped = JellyfinProvider.libraryItem(fromAlbum: item)
        #expect(mapped.lastPlayedAt == JellyfinProvider.epochMs(fromJFDate: "2027-01-15T10:00:00.0000000Z"))
        #expect(mapped.lastPlayedAt != nil)
    }

    @Test("an OpenSubsonic shelf names it with played; a Subsonic without OpenSubsonic names nothing")
    func subsonicNamesTheListen() throws {
        let open = try JSONDecoder().decode(SubsonicAlbum.self,
            from: Data(#"{"id":"al-1","name":"A","played":"2027-01-15T10:00:00Z"}"#.utf8))
        #expect(open.played == "2027-01-15T10:00:00Z")
        let expected = try #require(ISO8601DateFormatter().date(from: "2027-01-15T10:00:00Z")).timeIntervalSince1970 * 1000
        #expect(SubsonicProvider.libraryItem(from: open).lastPlayedAt == expected)
        let plain = try JSONDecoder().decode(SubsonicAlbum.self, from: Data(#"{"id":"al-2","name":"B"}"#.utf8))
        #expect(SubsonicProvider.libraryItem(from: plain).lastPlayedAt == nil)
    }

    @Test("the shelf's times are its albums' last listens, in seconds")
    func theShelfTimes() {
        let times = RecentlyPlayedRow.shelfTimes([album("a", lastPlayedMs: t0 * 1000), album("b", lastPlayedMs: nil)])
        #expect(times == ["a": t0])
    }

    @Test("a removed album stays out until a newer listen; an album without a time stays out")
    func theMarkHolds() {
        let hidden = ["a": t0, "b": t0, "c": t0]
        let ids = RecentlyPlayedRow.shelfAlbums(["a", "b", "c", "d"],
                                                times: ["a": t0, "b": t0 + 60], hidden: hidden)
        #expect(!ids.contains("a"), "the mark at its own listen holds")
        #expect(ids.contains("b"), "a newer listen, here or on another client, brings it back")
        #expect(!ids.contains("c"), "an album without a time (a Subsonic without OpenSubsonic) stays out")
        #expect(ids.contains("d"), "an album never removed stands")
    }

    @Test("the moment an album's remove marks is its newest listen: the server's, this device's or the shelf's")
    func theAlbumMoment() {
        let server = BookProgress(fraction: 0.5, isFinished: false, lastUpdate: t0 * 1000)
        #expect(RecentlyPlayedRow.albumMomentMs(server: server, position: nil, album: nil) == t0 * 1000)
        #expect(RecentlyPlayedRow.albumMomentMs(server: server, position: [10, (t0 + 30) * 1000], album: nil) == (t0 + 30) * 1000)
        #expect(RecentlyPlayedRow.albumMomentMs(server: server, position: nil, album: album("a", lastPlayedMs: (t0 + 90) * 1000)) == (t0 + 90) * 1000)
        #expect(RecentlyPlayedRow.albumMomentMs(server: nil, position: nil, album: nil) == 0)
    }

    @Test("the album tiles of Start and the mixed page hand their album to the remove", .needsTheSources)
    func theAlbumTilesHandTheirAlbum() throws {
        for file in ["Sources/Views/HomeView.swift", "Sources/Views/MixedMediaPage.swift"] {
            let text = try SourceTree.text(SourceTree.root.appendingPathComponent(file))
            #expect(text.contains("ListenAgainRemove(tile: SharedRows.listenAgainTile(id, album: item))"), "\(file) hands no album")
        }
        let rows = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/SharedRows.swift"))
        #expect(rows.contains("RecentlyPlayedRow.shelfAlbums("), "the row does not leave out a removed album")
    }
}
#endif
