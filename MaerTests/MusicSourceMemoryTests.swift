// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// What the music sources keep of a server: facts and stands through an
/// answer that fails.
@Suite(.ownStores) @MainActor
struct MusicSourceMemoryTests {
    @Test("an album whose own entry does not come keeps the title and artist seen before")
    func anAlbumKeepsItsFacts() async throws {
        let stand = try await JellyfinStand.start([
            "/Users/u/Items": #"{"Items": [{"Id": "s1", "Name": "Song", "Album": "Tag", "RunTimeTicks": 10000000}]}"#,
            "/Users/u/Items/a1": #"{"Id": "a1", "Name": "Debut", "AlbumArtist": "Anna", "ProductionYear": 1993}"#])
        defer { stand.stop() }
        _ = try await stand.provider.fetchItemDetail(itemId: "jf:album:a1")
        stand.block("/Users/u/Items/a1")
        let metadata = try await stand.provider.fetchItemDetail(itemId: "jf:album:a1").media.metadata
        #expect(metadata?.title == "Debut")
        #expect(metadata?.authorName == "Anna")
        #expect(metadata?.publishedYear?.value == "1993")
    }

    @Test("a book of one file marked played elsewhere opens as finished, also without a position")
    func aPlayedBookIsFinished() async throws {
        let stand = try await JellyfinStand.start([
            "/Users/u/Items/b1": #"{"Id": "b1", "Name": "B", "Type": "AudioBook", "RunTimeTicks": 1000000000, "UserData": {"PlaybackPositionTicks": 0, "Played": true}}"#])
        defer { stand.stop() }
        let progress = try await stand.provider.fetchItemDetail(itemId: "jf:book:b1").userMediaProgress
        #expect(progress?.isFinished == true, "the detail does not know what the shelf shows")
        #expect(progress?.currentTime == 100)
    }

    // MARK: The stands

    private static func keepStand(_ id: String) {
        ListeningStore.record(id, position: 40, duration: 100, atMs: Date().timeIntervalSince1970 * 1000)
    }

    @Test("Jellyfin: a server that answers nothing fails, the caller keeps what it had")
    func jellyfinWithoutAnAnswerFails() async throws {
        let stand = try await JellyfinStand.start(["/Users/u/Items": #"{"Items": [{"Id": "p", "Name": "P", "RunTimeTicks": 1000000000}]}"#])
        defer { stand.stop() }
        Self.keepStand("jf:playlist:p")
        #expect(try await stand.provider.fetchAllProgress()["jf:playlist:p"]?.currentTime == 40)
        stand.block("/Users/u/Items")
        await #expect(throws: (any Error).self, "no answer reads as no stand") { _ = try await stand.provider.fetchAllProgress() }
    }

    @Test("Jellyfin: playlists that do not read keep their stands beside the books that do")
    func jellyfinKeepsTheStandsOfItsPlaylists() async throws {
        let stand = try await JellyfinStand.start([
            "/Users/u/Items": #"{"Items": [{"Id": "p", "Name": "P", "RunTimeTicks": 1000000000}]}"#,
            "/Users/u/Items?ParentId=v": #"{"Items": [{"Id": "b1", "Name": "B", "Type": "AudioBook", "ParentId": "v", "RunTimeTicks": 1000000000, "UserData": {"PlaybackPositionTicks": 300000000}}]}"#])
        defer { stand.stop() }
        AppStorageKeys.jellyfinBooksViewIdValue = "v"
        Self.keepStand("jf:playlist:p")
        _ = try await stand.provider.fetchAllProgress()
        stand.answer("/Users/u/Items", "no JSON")
        let stands = try await stand.provider.fetchAllProgress()
        #expect(stands["jf:playlist:p"]?.currentTime == 40, "the stand of a playlist left Continue Listening")
        #expect(stands["jf:book:b1"]?.currentTime == 30)
    }

    nonisolated private static let playlists = #""playlists": {"playlist": [{"id": "p", "name": "P", "duration": 100}, {"id": "q", "name": "Q", "duration": 100}]}"#

    @Test("Subsonic: a server that answers nothing fails, one without bookmarks answers with the stands of this device")
    func subsonicWithoutAnAnswerFails() async throws {
        let stand = try await SubsonicStand.start(["getPlaylists": Self.playlists])
        defer { stand.stop() }
        Self.keepStand("sub:playlist:p")
        stand.block("getBookmarks")
        #expect(try await stand.provider.fetchAllProgress()["sub:playlist:p"]?.currentTime == 40)
        stand.block("getPlaylists")
        await #expect(throws: (any Error).self, "no answer reads as no stand") { _ = try await stand.provider.fetchAllProgress() }
    }

    /// `prefix` names the source; the list `p` was seen before the server fell silent.
    @Test("a server that answers nothing hands the stands of this device along with its failure, the union of both too", arguments: ["sub", "jf"])
    func theFailureCarriesTheOwnStands(prefix: String) async throws {
        let sub = try await SubsonicStand.start(["getPlaylists": Self.playlists])
        let jf = try await JellyfinStand.start(["/Users/u/Items": #"{"Items": [{"Id": "p", "Name": "P", "RunTimeTicks": 1000000000}]}"#])
        defer { sub.stop(); jf.stop() }
        let source: any MusicProvider = prefix == "sub" ? sub.provider : jf.provider
        let list = "\(prefix):playlist:p"
        _ = try await source.fetchAllProgress()
        for endpoint in ["getPlaylists", "getBookmarks"] { sub.block(endpoint) }
        jf.block("/Users/u/Items")
        // Heard since the last answer.
        Self.keepStand(list)
        for asked in [source, MusicUnion(sources: [source])] {
            var caught: (any Error)?
            do { _ = try await asked.fetchAllProgress() } catch { caught = error }
            let unread = try #require(caught as? ProgressUnread, "the failure carries nothing: \(String(describing: caught))")
            #expect(unread.own[list]?.currentTime == 40, "what this device heard is lost until the server answers")
        }
    }

    @Test("the union takes the stands this device kept of a source that fails beside one that answers")
    func theUnionTakesTheOwnStands() async throws {
        let sub = InMemoryMusicServer(prefix: "sub"), jf = InMemoryMusicServer(prefix: "jf")
        jf.progress = ["jf:album:2": BookProgress(fraction: 0.6, isFinished: false, lastUpdate: 1)]
        sub.refuses = [.progress]
        sub.refusal = ProgressUnread(own: ["sub:album:1": BookProgress(fraction: 0.2, isFinished: false, lastUpdate: 1)],
                                     cause: URLError(.timedOut))
        let stands = try await MusicUnion(sources: [sub, jf]).fetchAllProgress()
        #expect(stands["sub:album:1"]?.fraction == 0.2, "the album heard here left the row")
        #expect(stands["jf:album:2"]?.fraction == 0.6)
    }

    @Test("Subsonic: a bookmarked playlist whose songs do not read keeps the stand of this device")
    func subsonicKeepsTheStandOfAnUnreadPlaylist() async throws {
        // Beside it an album that reads, so the server's stands answer.
        let mark = { (item: String) in
            #"{"position": 20000, "comment": "\#(item)", "changed": "2026-01-01T00:00:00Z", "entry": {"id": "s1", "title": "One"}}"#
        }
        let stand = try await SubsonicStand.start([
            "getPlaylists": Self.playlists,
            "getAlbum": #""album": {"id": "a", "name": "A", "song": [{"id": "s1", "title": "One", "duration": 100}]}"#,
            "getBookmarks": #""bookmarks": {"bookmark": [\#(mark("sub:playlist:p")), \#(mark("sub:album:a"))]}"#])
        defer { stand.stop() }
        Self.keepStand("sub:playlist:p")
        stand.block("getPlaylist")
        let stands = try await stand.provider.fetchAllProgress()
        #expect(stands["sub:playlist:p"]?.currentTime == 40, "the playlist left Continue Listening")
        #expect(stands["sub:album:a"]?.currentTime == 20)
    }

    // MARK: Nobody to ask

    /// The settings of this case name no server, so a reload leaves the
    /// provider without a client.
    @Test("without a sign-in the songs of an album did not come, they are not none", arguments: ["sub:album:a", "jf:album:a"])
    func withoutAClientTheSongsDidNotCome(album: String) async throws {
        let sub = try await SubsonicStand.start(["getAlbum": #""album": {"id": "a", "name": "A", "song": []}"#])
        let jf = try await JellyfinStand.start(["/Users/u/Items": #"{"Items": []}"#])
        defer { sub.stop(); jf.stop() }
        let source: any MusicProvider = album.hasPrefix("sub:") ? sub.provider : jf.provider
        guard case .empty = await CollectionSongs.serverPool(album, from: source) else {
            Issue.record("the precondition: an album without songs is empty")
            return
        }
        sub.provider.reloadConfig()
        jf.provider.reloadConfig()
        if case .unavailable = await CollectionSongs.serverPool(album, from: source) {} else {
            Issue.record("an album nobody was asked for reads as empty")
        }
    }

    @Test("without a sign-in no playlist is made, which throws; a server that does not name the new one answers none")
    func withoutAClientNoPlaylistIsMade() async throws {
        let sub = try await SubsonicStand.start()
        let jf = try await JellyfinStand.start()
        defer { sub.stop(); jf.stop() }
        #expect(try await sub.provider.createPlaylist(name: "n") == nil, "the precondition: made, but not named")
        sub.provider.reloadConfig()
        jf.provider.reloadConfig()
        for source in [sub.provider, jf.provider] as [any MusicProvider] {
            await #expect(throws: (any Error).self, "\(source.providerId): none reads as a list that was made") {
                _ = try await source.createPlaylist(name: "n")
            }
        }
    }

    @Test("Subsonic: a server that does not answer is said with the number the system reported, and counts as not reached")
    func silenceCarriesItsNumber() async throws {
        let stand = try await SubsonicStand.start()
        let client = try #require(SubsonicClient(serverURL: stand.server.url().absoluteString, username: "hoerer", password: "geheim-42"))
        stand.stop()
        var caught: (any Error)?
        do { try await client.ping() } catch { caught = error }
        let error = try #require(caught)
        let numbers = [URLError.Code.cannotConnectToHost, .networkConnectionLost].map { " (\($0.rawValue))" }
        #expect(numbers.contains { ErrorSentence.of(error).hasSuffix($0) }, "\(ErrorSentence.of(error))")
        #expect(NetworkStatus.isOfflineError(error), "a server not reached is no longer one")
    }

    // MARK: The offer of a key

    @Test("a server that offered no key is asked again after an update, and only then")
    func theKeyOfferIsAskedPerVersion() async throws {
        let state = Mutex((version: "1.0", offers: false))
        let server = try await LoopbackServer.start { request in
            let now = state.withLock { $0 }
            let extensions = now.offers ? #"[{"name": "apiKeyAuthentication", "versions": [1]}]"# : "[]"
            return .answer(.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1", "type": "other", "serverVersion": "\#(now.version)", "openSubsonicExtensions": \#(extensions)}}"#))
        }
        let address = server.url("/music")
        let key = SubsonicClient.serverKey(for: address)
        defer { server.stop(); SubsonicClient.forgetKeyChoice(server: key) }
        let made = SubsonicClient(serverURL: address.absoluteString, username: "hoerer", password: "geheim-42",
                                  apiKey: "key-7", keyTransportIsSafe: { _ in true })
        let client = try #require(made)
        let asked = { server.requests.filter { SubsonicStand.endpoint($0) == "getOpenSubsonicExtensions" }.count }
        try await client.ping()
        try await client.ping()
        #expect(asked() == 1, "asked \(asked()) times at one version")
        state.withLock { $0 = (version: "2.0", offers: true) }
        // The first answer after the update names the new version.
        try await client.ping()
        try await client.ping()
        #expect(asked() == 2, "the no of the old version holds for the new one")
        #expect(SubsonicClient.keyOffered(server: key))
    }
}
#endif
