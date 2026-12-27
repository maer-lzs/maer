// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Combine
import Foundation
import Synchronization
import Testing
@testable import Maer

/// A long list reaches a server playlist in parts, and a part can fail
/// behind others that landed. What landed stays landed: the next tap sends
/// the rest, and the card asks for the songs of now.
@Suite(.ownStores) @MainActor
struct LongPlaylistChangeTests {
    /// A server with one playlist `p`, of either protocol. It keeps the
    /// songs it takes and refuses the write a test names, counted from one;
    /// `losesTheAnswer` does that write and answers with the failure.
    nonisolated private final class Keeper: Sendable {
        private struct State {
            var songs: [String]
            var writes = 0
        }
        private let state: Mutex<State>
        private let refused: Int
        private let losesTheAnswer: Bool

        init(songs: [String] = [], refusing refused: Int, losesTheAnswer: Bool = false) {
            state = Mutex(State(songs: songs))
            self.refused = refused
            self.losesTheAnswer = losesTheAnswer
        }

        var songs: [String] { state.withLock { $0.songs } }

        /// False when this write is the refused one.
        private func write(_ change: (inout [String]) -> Void) -> Bool {
            state.withLock { state in
                state.writes += 1
                let refuses = state.writes == refused
                if !refuses || losesTheAnswer { change(&state.songs) }
                return !refuses
            }
        }

        func subsonic(_ request: LoopbackServer.Request) -> LoopbackServer.Reply {
            if SubsonicStand.endpoint(request) == "updatePlaylist" {
                let added = (URLComponents(string: request.target)?.queryItems ?? [])
                    .filter { $0.name == "songIdToAdd" }.compactMap(\.value)
                guard write({ $0 += added }) else { return .answer(.status(403)) }
            }
            let entries = songs.map { #"{"id": "\#($0)", "title": "\#($0)"}"# }.joined(separator: ",")
            return .answer(.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1", "playlist": {"id": "p", "name": "P", "entry": [\#(entries)]}}}"#))
        }

        func jellyfin(_ request: LoopbackServer.Request) -> LoopbackServer.Reply {
            switch request.method {
            case "POST":
                let added = (request.query("Ids") ?? "").components(separatedBy: ",")
                return .answer(.status(write { $0 += added } ? 204 : 403))
            case "DELETE":
                let gone = Set((request.query("EntryIds") ?? "").components(separatedBy: ","))
                return .answer(.status(write { $0.removeAll { gone.contains("e-\($0)") } } ? 204 : 403))
            default:
                let items = songs.map { #"{"Id": "\#($0)", "Name": "\#($0)", "Artists": ["\#($0)"], "PlaylistItemId": "e-\#($0)"}"# }
                return .answer(.json(#"{"Items": [\#(items.joined(separator: ","))]}"#))
            }
        }
    }

    private static func start(_ server: ServerPlaylistChangeTests.Server, _ keeper: Keeper) async throws
        -> (provider: any MusicProvider, prefix: String, stop: () -> Void) {
        switch server {
        case .subsonic:
            let loopback = try await LoopbackServer.start { keeper.subsonic($0) }
            let client = try #require(SubsonicClient(serverURL: loopback.url().absoluteString, username: "hoerer", password: "geheim-42"))
            return (SubsonicProvider(client: client), "sub", { loopback.stop() })
        case .jellyfin:
            let loopback = try await LoopbackServer.start { keeper.jellyfin($0) }
            let client = JellyfinClient(serverURL: loopback.url().absoluteString, username: "hoerer", password: nil,
                                        deviceId: "device-long", accessToken: "token-1", userId: "u")
            return (JellyfinProvider(client: client), "jf", { loopback.stop() })
        }
    }

    @Test("a long add whose second part fails is finished by the next tap, and each song stands once",
          arguments: ServerPlaylistChangeTests.Server.allCases)
    func theNextTapSendsTheRest(_ server: ServerPlaylistChangeTests.Server) async throws {
        let keeper = Keeper(refusing: 2)
        let (provider, prefix, stop) = try await Self.start(server, keeper)
        defer { stop() }
        let songs = (0..<250).map { "s\($0)" }
        let titles = songs.map { "\(prefix):song:\($0)" }
        let presenter = PlaylistPresenter()
        presenter.askToAdd(titles)
        var told = 0
        let listening = provider.librarySynced.sink { told += 1 }
        defer { listening.cancel() }
        #expect(await !presenter.addToServer(titles, playlistItemId: "\(prefix):playlist:p", on: provider))
        #expect(presenter.message == String(localized: "Adding to the playlist did not fully work. Try again."))
        #expect(keeper.songs == Array(songs.prefix(100)), "the precondition: the first part landed")
        #expect(told == 1, "the count on the card stays the old one")
        #expect(await presenter.addToServer(titles, playlistItemId: "\(prefix):playlist:p", on: provider))
        #expect(keeper.songs == songs, "the part that had landed was added twice, or songs are missing")
    }

    @Test("a part that landed while its answer was lost is not added again, also when nothing is left to send",
          arguments: ServerPlaylistChangeTests.Server.allCases, [250, 200])
    func aLostAnswerDoublesNothing(_ server: ServerPlaylistChangeTests.Server, count: Int) async throws {
        let keeper = Keeper(refusing: 2, losesTheAnswer: true)
        let (provider, prefix, stop) = try await Self.start(server, keeper)
        defer { stop() }
        let songs = (0..<count).map { "s\($0)" }
        let titles = songs.map { "\(prefix):song:\($0)" }
        let list = "\(prefix):playlist:p"
        let presenter = PlaylistPresenter()
        #expect(await !presenter.addToServer(titles, playlistItemId: list, on: provider))
        #expect(keeper.songs == Array(songs.prefix(200)), "the precondition: both parts landed")
        #expect(await presenter.addToServer(titles, playlistItemId: list, on: provider))
        #expect(keeper.songs == songs, "songs stand twice, or are missing")
    }

    /// A list just made closes its form, so the person adds from the title
    /// again.
    @Test("the same titles added from their menu again send the rest; to a list changed since they all go",
          arguments: ServerPlaylistChangeTests.Server.allCases, [false, true])
    func anotherSheetSendsTheRest(_ server: ServerPlaylistChangeTests.Server, changed: Bool) async throws {
        let keeper = Keeper(refusing: 2)
        let (provider, prefix, stop) = try await Self.start(server, keeper)
        defer { stop() }
        let songs = (0..<120).map { "s\($0)" }
        let titles = songs.map { "\(prefix):song:\($0)" }
        let list = "\(prefix):playlist:p"
        let presenter = PlaylistPresenter()
        #expect(await !presenter.addToServer(titles, playlistItemId: list, on: provider))
        if changed { try await provider.addSongs(["own"], toPlaylistItemId: list) }
        let before = keeper.songs
        presenter.askToAdd(titles)
        #expect(await presenter.addToServer(titles, playlistItemId: list, on: provider))
        #expect(keeper.songs == (changed ? before + songs : songs), "songs stand twice, or are missing")
    }

    @Test("a long removal whose second part fails leaves the card and the rows to the songs of now")
    func aBrokenRemovalIsSeen() async throws {
        let songs = (0..<150).map { "s\($0)" }
        let keeper = Keeper(songs: songs, refusing: 2)
        let (provider, prefix, stop) = try await Self.start(.jellyfin, keeper)
        defer { stop() }
        let list = "\(prefix):playlist:p"
        #expect(await provider.playlistArtistNames(forItemId: list) == songs)
        // The rows a page drew, which a removal is held against.
        _ = try await provider.fetchItemDetail(itemId: list)
        await #expect(throws: (any Error).self) {
            try await provider.removeSongs(at: Array(songs.indices), fromPlaylistItemId: list)
        }
        #expect(keeper.songs == Array(songs.dropFirst(100)), "the precondition: the first part is gone")
        #expect(await provider.playlistArtistNames(forItemId: list) == Array(songs.dropFirst(100)), "the card names songs that are gone")
    }

    // MARK: A playlist whose server is silent

    /// A server with an empty playlist `q`, silent about it once blocked.
    private static func emptyList(_ server: ServerPlaylistChangeTests.Server) async throws
        -> (provider: any MusicProvider, prefix: String, block: () -> Void, stop: () -> Void) {
        switch server {
        case .subsonic:
            let stand = try await SubsonicStand.start(["getPlaylist": #""playlist": {"id": "q", "name": "Q", "entry": []}"#])
            return (stand.provider, "sub", { stand.block("getPlaylist") }, { stand.stop() })
        case .jellyfin:
            let stand = try await JellyfinStand.start(["/Playlists/q/Items": #"{"Items": []}"#])
            return (stand.provider, "jf", { stand.block("/Playlists/q/Items") }, { stand.stop() })
        }
    }

    @Test("copying a playlist whose server does not answer says it did not work; an empty one says there is nothing",
          arguments: ServerPlaylistChangeTests.Server.allCases)
    func aSilentServerIsNoEmptyList(_ server: ServerPlaylistChangeTests.Server) async throws {
        let (provider, prefix, block, stop) = try await Self.emptyList(server)
        defer { stop() }
        let presenter = PlaylistPresenter()
        #expect(await !presenter.addToServer(["\(prefix):playlist:q"], playlistItemId: "\(prefix):playlist:p", on: provider))
        #expect(presenter.message == String(localized: "Nothing to add."))
        block()
        #expect(await !presenter.addToServer(["\(prefix):playlist:q"], playlistItemId: "\(prefix):playlist:p", on: provider))
        #expect(presenter.message == String(localized: "Adding to the playlist did not fully work. Try again."), "a server that is silent reads as an empty playlist")
    }
}
#endif
