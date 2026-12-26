// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What a server playlist holds is the server's word at the moment it is
/// asked, and its card follows a change of its songs.
@MainActor
struct ServerPlaylistChangeTests {
    nonisolated enum Server: CaseIterable { case subsonic, jellyfin }

    /// One playlist on one of the two servers; `hold` gives it other songs,
    /// each by its id and its artist, on an album of its own.
    private struct Stand {
        let provider: any MusicProvider
        let list: String
        let hold: ([(String, String)]) -> Void
        let block: (Bool) -> Void
        let stop: () -> Void
    }

    private static let first = [("s1", "Anna"), ("s2", "Bert")]

    private static func stand(_ server: Server) async throws -> Stand {
        switch server {
        case .subsonic:
            func json(_ songs: [(String, String)]) -> String {
                let entries = songs.map { #"{"id": "\#($0.0)", "title": "\#($0.0)", "artist": "\#($0.1)", "albumId": "al-\#($0.0)", "coverArt": "al-\#($0.0)"}"# }
                return #""playlist": {"id": "p", "name": "P", "entry": [\#(entries.joined(separator: ", "))]}"#
            }
            let stand = try await SubsonicStand.start(["getPlaylist": json(first)])
            return Stand(provider: stand.provider, list: "sub:playlist:p", hold: { stand.answer("getPlaylist", json($0)) },
                         block: { stand.block("getPlaylist", $0) }, stop: { stand.stop() })
        case .jellyfin:
            func json(_ songs: [(String, String)]) -> String {
                let items = songs.map { #"{"Id": "\#($0.0)", "Name": "\#($0.0)", "Artists": ["\#($0.1)"], "AlbumId": "al-\#($0.0)", "PlaylistItemId": "e-\#($0.0)"}"# }
                return #"{"Items": [\#(items.joined(separator: ", "))]}"#
            }
            let path = "/Playlists/p/Items"
            let stand = try await JellyfinStand.start([path: json(first)])
            return Stand(provider: stand.provider, list: "jf:playlist:p", hold: { stand.answer(path, json($0)) },
                         block: { stand.block(path, $0) }, stop: { stand.stop() })
        }
    }

    @Test("a copy of a playlist takes the songs it holds now, after an add here and after one elsewhere", .ownStores, arguments: Server.allCases)
    func aCopyTakesTheSongsOfNow(_ server: Server) async throws {
        let stand = try await Self.stand(server)
        defer { stand.stop() }
        _ = try await stand.provider.fetchItemDetail(itemId: stand.list)
        #expect(await stand.provider.songIds(forItemId: stand.list) == ["s1", "s2"])
        try await stand.provider.addSongs(["s3"], toPlaylistItemId: stand.list)
        stand.hold(Self.first + [("s3", "Cleo")])
        #expect(await stand.provider.songIds(forItemId: stand.list) == ["s1", "s2", "s3"], "the song added here is missing in the copy")
        stand.hold([("s3", "Cleo")])
        #expect(await stand.provider.songIds(forItemId: stand.list) == ["s3"], "the copy takes a list from before")
        stand.block(true)
        #expect(await stand.provider.songIds(forItemId: stand.list).isEmpty, "a list that cannot be read gives a former one")
    }

    /// The rows a page drew are what a removal is held against, so a
    /// question for the songs in between must not replace them.
    @Test("a removal is held against the rows shown, also after a copy was made in between", .ownStores, arguments: Server.allCases)
    func aCopyLeavesTheRowsShown(_ server: Server) async throws {
        let stand = try await Self.stand(server)
        defer { stand.stop() }
        _ = try await stand.provider.fetchItemDetail(itemId: stand.list)
        stand.hold([("s2", "Bert"), ("s3", "Cleo")])
        _ = await stand.provider.songIds(forItemId: stand.list)
        await #expect(throws: PlaylistRemoval.Changed.self, "another song than the row's was removed") {
            try await stand.provider.removeSongs(at: [0], fromPlaylistItemId: stand.list)
        }
    }

    nonisolated enum Change: CaseIterable { case add, remove, delete }

    @Test("after a change of its songs the card of a playlist names the artists and shows the covers of now", .ownStores,
          arguments: Server.allCases, Change.allCases)
    func theCardFollowsTheChange(_ server: Server, _ change: Change) async throws {
        let stand = try await Self.stand(server)
        defer { stand.stop() }
        let provider = stand.provider
        _ = try await provider.fetchItemDetail(itemId: stand.list)
        #expect(await provider.playlistArtistNames(forItemId: stand.list) == ["Anna", "Bert"])
        #expect(await provider.playlistMosaicCoverIDs(forItemId: stand.list) == ["al-s1", "al-s2"])
        switch change {
        case .add: try await provider.addSongs(["s3"], toPlaylistItemId: stand.list)
        case .remove: try await provider.removeSongs(at: [0], fromPlaylistItemId: stand.list)
        case .delete: try await provider.deletePlaylist(itemId: stand.list)
        }
        stand.hold([("s3", "Cleo")])
        #expect(await provider.playlistArtistNames(forItemId: stand.list) == ["Cleo"], "the card names the artists from before")
        #expect(await provider.playlistMosaicCoverIDs(forItemId: stand.list) == ["al-s3"])
    }

    @Test("a card on the screen asks its artists and covers again when its list changed, and only then")
    func theCardAsksAgain() {
        func key(songs: Int, changedAt: Double?) -> String {
            PlaylistCardSource.server(MusicPlaylist(id: "p", itemId: "sub:playlist:p", name: "P", songCount: songs,
                                                    duration: nil, changedAt: changedAt)).mosaicKey
        }
        #expect(key(songs: 2, changedAt: nil) != key(songs: 3, changedAt: nil), "an added song leaves the card as it was")
        #expect(key(songs: 2, changedAt: 1) != key(songs: 2, changedAt: 2), "an exchanged song leaves the card as it was")
        #expect(key(songs: 2, changedAt: 1) == key(songs: 2, changedAt: 1))
    }
}
#endif
