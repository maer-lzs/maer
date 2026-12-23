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

    /// The row reads what the process holds beside the shelf, so the case
    /// asks only for its own two albums.
    @Test("a tile of the row takes its album out of the row until the album is heard again, and leaves the others", .ownStores)
    @MainActor func aTileTakesItsAlbumOut() throws {
        AppStorageKeys.jellyfinEnabledValue = true
        let mine = "jf:album:\(UUID().uuidString)", other = "jf:album:\(UUID().uuidString)"
        func row(heardAgain: Bool = false) -> [String] {
            let shelf = [album(mine, lastPlayedMs: (t0 + (heardAgain ? 60 : 0)) * 1000), album(other, lastPlayedMs: t0 * 1000 - 1000)]
            return SharedRows.listenAgain(albums: SharedRows.musicHeard(shelf: shelf), continued: [], limit: Int.max).entries
                .compactMap { if case .album(let id) = $0, id == mine || id == other { id } else { nil } }
        }
        #expect(row() == [mine, other], "the precondition: both stand, the last heard first")
        let tile = try #require(SharedRows.listenAgainTile(mine, album: album(mine, lastPlayedMs: t0 * 1000)))
        #expect(tile == ListenAgainTile(id: mine, momentMs: t0 * 1000))
        tile.remove()
        #expect(row() == [other], "the removed album still stands")
        #expect(row(heardAgain: true) == [mine, other], "a newer listen does not bring it back")
        AppStorageKeys.jellyfinEnabledValue = false
        #expect(row().isEmpty, "albums of a music server stand though none is set up")
    }
}
#endif
