// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Combine
import Foundation
@testable import Maer

/// The music sync core. A successful run records exactly one
/// `.music` history entry (correct counters) and fires the `librarySynced`
/// signal (the live Music tab reloads on it); a failed run records an error
/// entry and stays silent. Each case has a provider of its own.
@MainActor
struct SubsonicSyncTests {
    private final class MockHistoryStore: SyncHistoryStoring {
        var entries: [SyncHistoryEntry] = []
        var lastChecked: [String: Date] = [:]
        func append(_ entry: SyncHistoryEntry) { entries.append(entry) }
        func noteChecked(_ service: SyncHistoryEntry.Service, at date: Date) {
            lastChecked[service.rawValue] = date
        }
    }

    private func album(id: String, songs: Int) -> SubsonicAlbum {
        SubsonicAlbum(id: id, name: "Album \(id)", artist: "Artist", artistId: nil,
                      coverArt: nil, songCount: songs, duration: nil, year: nil,
                      genre: nil, created: nil, musicBrainzId: nil, song: nil)
    }

    private func ownProvider(history: MockHistoryStore) throws -> SubsonicProvider {
        let provider = SubsonicProvider(client: try #require(SubsonicClient(serverURL: "https://music.example", username: "hoerer", password: "geheim-42")))
        provider.historyStore = history
        return provider
    }

    @Test("success: one .music entry with album/song counters, signal fired", .ownStores)
    func successRecordsAndSignals() async throws {
        let mock = MockHistoryStore()
        let provider = try ownProvider(history: mock)
        var signals = 0
        let sub = provider.librarySynced.sink { signals += 1 }
        defer { sub.cancel() }

        let result = await provider.runLibrarySync {
            [self.album(id: "a1", songs: 10), self.album(id: "a2", songs: 5)]
        }

        #expect(result == nil)
        #expect(signals == 1)
        #expect(mock.entries.count == 1)
        let entry = mock.entries.first
        #expect(entry?.service == .music)
        #expect(entry?.error == nil)
        #expect(entry?.counters.first { $0.key == .albumsUpdated }?.value == 2)
        #expect(entry?.counters.first { $0.key == .songsUpdated }?.value == 15)
    }

    /// Asked through the protocol: its default says every source is there.
    @Test("a source that is switched off is not available, asked as any source", .ownStores)
    func availabilityDispatchesDynamically() throws {
        let provider: any AudioProvider = try ownProvider(history: MockHistoryStore())
        AppStorageKeys.musicTabEnabledValue = true
        AppStorageKeys.subsonicModes = SourceModes(servesMusic: true, servesAudiobooks: false)
        AppStorageKeys.subsonicEnabledValue = true
        #expect(provider.isAvailable, "the precondition: with a client and switched on it is there")
        AppStorageKeys.subsonicEnabledValue = false
        #expect(provider.isAvailable == false)
    }

    @Test("failure: error entry recorded, no signal", .ownStores)
    func failureRecordsErrorSilently() async throws {
        let mock = MockHistoryStore()
        let provider = try ownProvider(history: mock)
        var signals = 0
        let sub = provider.librarySynced.sink { signals += 1 }
        defer { sub.cancel() }

        let result = await provider.runLibrarySync {
            throw URLError(.notConnectedToInternet)
        }

        #expect(result != nil)
        #expect(signals == 0)
        #expect(mock.entries.count == 1)
        #expect(mock.entries.first?.service == .music)
        #expect(mock.entries.first?.error != nil)
        #expect(mock.entries.first?.counters.isEmpty == true)
    }

    // Cancellation is never translated into SubsonicError.network.
    @Test("isCancellation: task+URL cancellation true, transport errors false")
    func cancellationDetection() {
        #expect((CancellationError() as Error).isCancellation)
        #expect((URLError(.cancelled) as Error).isCancellation)
        #expect(!(URLError(.notConnectedToInternet) as Error).isCancellation)
        #expect(!(URLError(.timedOut) as Error).isCancellation)
        #expect(!(SubsonicClient.SubsonicError.network as Error).isCancellation)
    }

    // Bookmark continue-scope. Playlists AND albums, in every
    // mode; single songs never.
    @Test("continueScope: playlists and albums always, songs never (M1)")
    func continueScopeM1() {
        #expect(SubsonicProvider.continueScope(itemId: "sub:playlist:p1"))
        #expect(SubsonicProvider.continueScope(itemId: "sub:album:a1"))
        #expect(!SubsonicProvider.continueScope(itemId: "sub:song:s1"))
    }

    // Playlist basics: index-based removal. ONE request carries all indices
    // (server resolves against one snapshot; the duplicate-song case removes
    // exactly the addressed position, not both copies).
    @Test("removeIndexItems: one request, all indices, duplicates stay precise")
    func removeIndexItems() {
        let items = SubsonicClient.removeIndexItems([1, 3])
        #expect(items.map(\.name) == ["songIndexToRemove", "songIndexToRemove"])
        #expect(items.map(\.value) == ["1", "3"])
        // Playlist [A, B, A]: removing index 2 addresses ONLY the second A.
        #expect(SubsonicClient.removeIndexItems([2]).map(\.value) == ["2"])
    }

    // Funkwhale sends ids as NUMBERS.
    @Test("Lenient id decode: string and int, all four DTOs share it")
    func lenientIDDecoding() throws {
        let album = try JSONDecoder().decode(SubsonicAlbum.self,
            from: Data(#"{"id":7,"name":"A"}"#.utf8))
        #expect(album.id == "7")
        let albumS = try JSONDecoder().decode(SubsonicAlbum.self,
            from: Data(#"{"id":"al-7"}"#.utf8))
        #expect(albumS.id == "al-7")
        let song = try JSONDecoder().decode(SubsonicSong.self,
            from: Data(#"{"id":42,"title":"T"}"#.utf8))
        #expect(song.id == "42")
        let artist = try JSONDecoder().decode(SubsonicArtist.self,
            from: Data(#"{"id":9}"#.utf8))
        #expect(artist.id == "9")
        let playlist = try JSONDecoder().decode(SubsonicPlaylist.self,
            from: Data(#"{"id":3,"name":"P"}"#.utf8))
        #expect(playlist.id == "3")
    }

    // Booksonic negotiates the protocol version down.
    @Test("Version negotiation persists per server: another server on the same host keeps its own", .ownStores)
    func versionNegotiation() throws {
        let booksonic = SubsonicClient.serverKey(for: try #require(URL(string: "https://host.example:4533")))
        let navidrome = SubsonicClient.serverKey(for: try #require(URL(string: "https://host.example/music")))
        #expect(SubsonicClient.negotiatedVersion(server: booksonic) == nil)
        SubsonicClient.persistNegotiated("1.15.0", server: booksonic)
        #expect(SubsonicClient.negotiatedVersion(server: booksonic) == "1.15.0")
        #expect(SubsonicClient.negotiatedVersion(server: navidrome) == nil,
                "a server that answered 30 pinned every server on its host to the old version")
    }

    /// Two servers at one host and port: the one below `/old` refuses the
    /// newer version with error 30.
    @Test("a client goes down to the older version at the server that asks for it, and only there", .ownStores)
    func theClientKeepsTheVersionPerServer() async throws {
        let server = try await LoopbackServer.start { request in
            if request.path.hasPrefix("/old/"), request.query("v") != "1.15.0" {
                return .answer(.json(#"{"subsonic-response": {"status": "failed", "version": "1.15.0", "error": {"code": 30, "message": "newer client"}}}"#))
            }
            return .answer(.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1"}}"#))
        }
        defer { server.stop() }
        func client(_ path: String) throws -> SubsonicClient {
            try #require(SubsonicClient(serverURL: server.url(path).absoluteString, username: "hoerer", password: "geheim-42"))
        }
        try await client("/old").ping()
        #expect(server.requests.map { $0.query("v") } == ["1.16.1", "1.15.0"], "error 30 is not asked again with the older version")
        try await client("/old").ping()
        #expect(server.requests.last?.query("v") == "1.15.0", "the version of the server is forgotten")
        try await client("/new").ping()
        #expect(server.requests.count == 4 && server.requests.last?.query("v") == "1.16.1", "the other server on the host is asked with the old version")
    }
}
#endif
