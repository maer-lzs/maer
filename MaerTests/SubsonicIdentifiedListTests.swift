// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import os
@testable import Maer

/// A Subsonic entry without an id leaves its list; the rest of the answer
/// stands. A list that lost an entry is not the whole list: it removes
/// nothing on the device and on the server.
struct SubsonicIdentifiedListTests {
    private func body(_ json: String) throws -> SubsonicBody {
        try JSONDecoder().decode(SubsonicEnvelope.self,
                                 from: Data(#"{"subsonic-response":{"status":"ok",\#(json)}}"#.utf8)).subsonicResponse
    }

    // MARK: Removing by position from a shortened list

    @Test("a playlist that lost an entry removes nothing by position: the server would remove another song")
    func aShortenedListRemovesNothing() {
        #expect(!PlaylistRemoval.mayRemove(dropped: 1), "positions after the lost entry point at other songs")
        #expect(PlaylistRemoval.mayRemove(dropped: 0))
    }

    @Test("removing from a playlist whose answer lost an entry is refused and asks the server for no change; a whole one is removed from")
    @MainActor
    func removingAsksTheRule() async throws {
        let stand = try await SubsonicStand.start([
            "getPlaylist": #""playlist": {"id": "p", "name": "P", "entry": [{"id": "s1", "title": "One"}, {"id": "s2", "title": "Two"}]}"#])
        defer { stand.stop() }
        _ = try await stand.provider.fetchItemDetail(itemId: "sub:playlist:p")
        // The rows shown still hold their songs; one after them lost its id.
        stand.answer("getPlaylist", #""playlist": {"id": "p", "name": "P", "entry": [{"id": "s1", "title": "One"}, {"id": "s2", "title": "Two"}, {"title": "no id"}]}"#)
        await #expect(throws: PlaylistRemoval.Changed()) {
            try await stand.provider.removeSongs(at: [1], fromPlaylistItemId: "sub:playlist:p")
        }
        #expect(stand.asked("updatePlaylist").isEmpty, "a playlist that lost an entry is still removed from by position")

        stand.answer("getPlaylist", #""playlist": {"id": "p", "name": "P", "entry": [{"id": "s1", "title": "One"}, {"id": "s2", "title": "Two"}]}"#)
        _ = try await stand.provider.fetchItemDetail(itemId: "sub:playlist:p")
        try await stand.provider.removeSongs(at: [1], fromPlaylistItemId: "sub:playlist:p")
        #expect(stand.asked("updatePlaylist").map { $0.query("songIndexToRemove") } == ["1"])
    }

    // MARK: Lists keep what has an id

    @Test("an album with a song without an id keeps the other songs")
    func anAlbumWithASongWithoutIdKeepsTheOthers() throws {
        let album = try body(#""album":{"id":"al1","name":"A","song":[{"id":"s1","title":"one"},{"title":"no id"},{"id":"s3","title":"three"}]}"#).album
        #expect(album?.song?.map(\.id) == ["s1", "s3"])
    }

    @Test("a playlist with an entry without an id keeps the other entries")
    func aPlaylistWithAnEntryWithoutIdKeepsTheOthers() throws {
        let list = try body(#""playlist":{"id":"p1","name":"P","entry":[{"id":"s1"},{"title":"no id"}]}"#).playlist
        #expect(list?.entry?.map(\.id) == ["s1"])
    }

    @Test("a search keeps the songs, albums and artists that have an id")
    func searchKeepsWhatHasAnId() throws {
        let found = try body(#"""
            "searchResult3":{"artist":[{"id":"ar1","name":"X"},{"name":"no id"}],
            "album":[{"name":"no id"},{"id":"al1","name":"Y"}],
            "song":[{"id":"s1"},{"title":"no id"}]}
            """#).searchResult3
        #expect(found?.artist?.map(\.id) == ["ar1"])
        #expect(found?.album?.map(\.id) == ["al1"])
        #expect(found?.song?.map(\.id) == ["s1"])
    }

    @Test("an entry with an id that does not decode still fails, as before")
    func anEntryWithAnIdThatDoesNotDecodeStillFails() {
        #expect(throws: (any Error).self) {
            _ = try body(#""album":{"id":"al1","song":[{"id":"s1","duration":"long"}]}"#)
        }
    }

    @Test("a list in a synthesized answer keeps what has an id, as a hand-written one does")
    func aSynthesizedListKeepsWhatHasAnId() throws {
        let starred = try body(#""starred2":{"song":[{"title":"no id"},{"id":"s2"}],"album":[{"id":"al1"}]}"#).starred2
        #expect(starred?.song?.map(\.id) == ["s2"])
    }

    /// Every list of songs, albums, artists and playlists an answer can
    /// carry: its JSON around the entries, and the ids read from it.
    nonisolated static let lists: [(json: String, ids: @Sendable (SubsonicBody) -> [String]?)] = [
        (#""albumList2":{"album":[#]}"#, { $0.albumList2?.album?.map(\.id) }),
        (#""album":{"id":"x","song":[#]}"#, { $0.album?.song?.map(\.id) }),
        (#""artists":{"index":[{"name":"A","artist":[#]}]}"#, { $0.artists?.index?.first?.artist?.map(\.id) }),
        (#""artist":{"id":"x","album":[#]}"#, { $0.artist?.album?.map(\.id) }),
        (#""searchResult3":{"artist":[#]}"#, { $0.searchResult3?.artist?.map(\.id) }),
        (#""searchResult3":{"album":[#]}"#, { $0.searchResult3?.album?.map(\.id) }),
        (#""searchResult3":{"song":[#]}"#, { $0.searchResult3?.song?.map(\.id) }),
        (#""playlists":{"playlist":[#]}"#, { $0.playlists?.playlist?.map(\.id) }),
        (#""playlist":{"id":"x","entry":[#]}"#, { $0.playlist?.entry?.map(\.id) }),
        (#""starred2":{"album":[#]}"#, { $0.starred2?.album?.map(\.id) }),
        (#""starred2":{"song":[#]}"#, { $0.starred2?.song?.map(\.id) }),
        (#""starred2":{"artist":[#]}"#, { $0.starred2?.artist?.map(\.id) }),
        (#""artistInfo2":{"similarArtist":[#]}"#, { $0.artistInfo2?.similarArtist?.map(\.id) }),
        (#""topSongs":{"song":[#]}"#, { $0.topSongs?.song?.map(\.id) }),
        (#""randomSongs":{"song":[#]}"#, { $0.randomSongs?.song?.map(\.id) }),
        (#""songsByGenre":{"song":[#]}"#, { $0.songsByGenre?.song?.map(\.id) }),
    ]

    @Test("every list of songs, albums, artists and playlists leaves out what has no id and keeps the rest", arguments: lists.indices)
    func everyListIsIdentified(_ index: Int) throws {
        let list = Self.lists[index]
        let entries = #"{"id":"e1","name":"One","title":"One"},{"name":"no id","title":"no id"},{"id":"e3","name":"Three","title":"Three"}"#
        let answer = try body(list.json.replacingOccurrences(of: "#", with: entries))
        #expect(list.ids(answer) == ["e1", "e3"], "\(list.json)")
    }

    // MARK: A list that lost an entry is not the whole list

    private func entry(_ id: String) -> SongCatalog.Entry {
        SongCatalog.Entry(id: id, title: id, artist: nil, album: nil, albumId: nil, duration: nil,
                          created: nil, played: nil, playCount: nil)
    }

    @Test("a whole load that lost an entry adds and removes nothing that is there")
    func aWholeLoadThatDroppedKeepsWhatIsThere() throws {
        let kept = SongCatalog(entries: [entry("a"), entry("b")], wholeAt: 100, serverCount: 2, serverLastScan: nil)
        let next = try #require(SongCatalogRule.afterDroppedWhole([entry("b"), entry("c")], dropped: 1, kept: kept,
                                                                  count: 3, lastScan: nil),
                                "a list that lost an entry took the place of the whole")
        #expect(Set(next.entries.map(\.id)) == ["a", "b", "c"])
        #expect(next.wholeAt == 100, "a list that lost an entry says it is whole")
    }

    /// A server with 501 songs and, after a scan, 51 new albums of one song
    /// each. In phase 0 a song and in phase 2 an album on the first, full
    /// page has no id; in phase 1 the list is whole.
    @Test("the song pages end at the number of entries that came, not at those that stayed", .ownStores)
    @MainActor
    func thePagesEndAtWhatCame() async throws {
        let phase = OSAllocatedUnfairLock(initialState: 0)
        let server = try await LoopbackServer.start { request in
            let entry: (String?, String) -> String = { id, rest in "{" + (id.map { #""id": "\#($0)", "# } ?? "") + rest + "}" }
            let ok: (String) -> LoopbackServer.Reply = { inner in
                .answer(.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1", \#(inner)}}"#))
            }
            let now = phase.withLock { $0 }
            switch SubsonicStand.endpoint(request) {
            case "getScanStatus":
                return ok(now == 2 ? #""scanStatus": {"count": 552, "lastScan": "2"}"# : #""scanStatus": {"count": 501, "lastScan": "1"}"#)
            case "search3":
                let first = min(Int(request.query("songOffset") ?? "") ?? 0, 501)
                let songs = (first..<min(first + 500, 501)).map {
                    entry(now == 0 && $0 == 7 ? nil : "s\($0)", #""title": "T\#($0)", "created": "2025-01-01T00:00:00Z""#)
                }
                return ok(#""searchResult3": {"song": [\#(songs.joined(separator: ","))]}"#)
            case "getAlbumList2":
                let first = min(Int(request.query("offset") ?? "") ?? 0, 51)
                let albums = (first..<min(first + 50, 51)).map {
                    entry($0 == 7 ? nil : "a\($0)", #""name": "A\#($0)", "created": "2025-06-01T00:00:00Z""#)
                }
                return ok(#""albumList2": {"album": [\#(albums.joined(separator: ","))]}"#)
            case "getAlbum":
                let id = request.query("id") ?? ""
                return ok(#""album": {"id": "\#(id)", "name": "A", "song": [{"id": "new-\#(id)", "title": "N", "created": "2025-06-01T00:00:00Z"}]}"#)
            default:
                return ok(#""type": "stand""#)
            }
        }
        defer { server.stop() }
        func provider() throws -> SubsonicProvider {
            SubsonicProvider(client: try #require(SubsonicClient(serverURL: server.url().absoluteString, username: "hoerer", password: "geheim-42")))
        }
        func songs(_ provider: SubsonicProvider) async throws -> [String] {
            try await provider.songPage(offset: 0, size: 2000, sort: .nameAZ).items.map(\.id)
        }
        let first = try provider()
        let shortened = try await songs(first)
        #expect(shortened.count == 500 && shortened.contains("sub:song:s500"), "the whole load ends at a page that lost an entry: \(shortened.count)")
        _ = await first.forgetSongCatalog(at: server.url(), user: "hoerer")

        phase.withLock { $0 = 1 }
        #expect(try await songs(provider()).count == 501, "the precondition: a whole list is held")
        phase.withLock { $0 = 2 }
        let last = try provider()
        let added = try await songs(last)
        #expect(added.contains("sub:song:new-a50"), "the new albums end at a page that lost an entry: \(added.count)")
        #expect(added.count == 551, "the album without an id came along, or a song of the held list went")
        _ = await last.forgetSongCatalog(at: server.url(), user: "hoerer")
    }
}
#endif
