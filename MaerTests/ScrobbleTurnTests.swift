// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A music server counts a play once per song, as the song starts; the
/// progress calls come every few seconds, so the rule decides which of them
/// counts.
struct ScrobbleTurnTests {
    private let songs: [ScrobbleTurn.Song] = [("a", 0), ("b", 180), ("c", 400)]

    @Test("the running song is the last begun one, with half a second of play")
    func thePlayingSongIsTheLastStarted() {
        #expect(ScrobbleTurn.song(at: 0, in: songs)?.id == "a")
        #expect(ScrobbleTurn.song(at: 179, in: songs)?.id == "a")
        #expect(ScrobbleTurn.song(at: 179.6, in: songs)?.id == "b", "half a second before the start counts for the next song")
        #expect(ScrobbleTurn.song(at: 500, in: songs)?.id == "c")
        #expect(ScrobbleTurn.song(at: -5, in: [("x", 10)]) == nil, "before the first song nothing plays")
        #expect(ScrobbleTurn.song(at: 5, in: []) == nil)
    }

    @Test("counting happens at the change of song, not at every call")
    func aPlayCountsOncePerSong() {
        let first = ScrobbleTurn.song(at: 10, in: songs)
        #expect(ScrobbleTurn.due(first, last: nil) == "a", "the first song counts")
        #expect(ScrobbleTurn.due(ScrobbleTurn.song(at: 40, in: songs), last: "a") == nil, "the same song again does not")
        #expect(ScrobbleTurn.due(ScrobbleTurn.song(at: 200, in: songs), last: "a") == "b", "the next song counts")
        #expect(ScrobbleTurn.due(nil, last: "a") == nil)
        // A count the server refused is forgotten by the provider (last nil)
        // and asked again at the next call.
        #expect(ScrobbleTurn.due(ScrobbleTurn.song(at: 210, in: songs), last: nil) == "b")
    }

    /// The booking a provider's `updateProgress` keeps, driven call by call
    /// with a server that refuses once.
    @Test("the book of counts: once per song, a refused one counts anew at the next call, a newly started piece counts again at its beginning")
    @MainActor
    func theBookCountsOncePerSongAndAsksARefusalAgain() async {
        final class Server { var sent: [String] = []; var refuses = false }
        let server = Server()
        let book = ScrobbleBook()
        let send: (String) async throws -> Void = { id in
            server.sent.append(id)
            if server.refuses { throw URLError(.badServerResponse) }
        }
        #expect(await book.count(ScrobbleTurn.song(at: 10, in: songs), in: "album", send: send) == nil)
        #expect(await book.count(ScrobbleTurn.song(at: 40, in: songs), in: "album", send: send) == nil)
        #expect(server.sent == ["a"], "the same song counts once")
        server.refuses = true
        let refused = await book.count(ScrobbleTurn.song(at: 200, in: songs), in: "album", send: send)
        #expect(refused?.song == "b", "a refused count comes back for the provider's line")
        #expect(book.last["album"] == nil, "a refused count is not booked as done")
        server.refuses = false
        #expect(await book.count(ScrobbleTurn.song(at: 210, in: songs), in: "album", send: send) == nil)
        #expect(server.sent == ["a", "b", "b"], "the next call asks the refused song again")
        #expect(book.last["album"] == "b")
        _ = await book.count(ScrobbleTurn.song(at: 10, in: songs), in: "other", send: send)
        #expect(server.sent.last == "a" && book.last["other"] == "a", "each item counts on its own")
        _ = await book.count(ScrobbleTurn.song(at: 390, in: songs), offset: 210, length: 220, in: "album", send: send)
        book.starts("album", songs: nil)
        _ = await book.count(ScrobbleTurn.song(at: 185, in: songs), offset: 5, length: 220, in: "album", send: send)
        #expect(server.sent == ["a", "b", "b", "a", "b"], "an item started anew counts its song again")
    }

    @Test("a refusal that arrives after the next song was counted leaves that song booked")
    @MainActor
    func aLateRefusalTakesBackOnlyItsOwn() async {
        var sent: [String] = []
        let book = ScrobbleBook()
        let refused = await book.count(ScrobbleTurn.song(at: 10, in: songs), in: "album") { id in
            sent.append(id)
            _ = await book.count(ScrobbleTurn.song(at: 200, in: songs), in: "album", send: { sent.append($0) })
            throw URLError(.timedOut)
        }
        #expect(refused?.song == "a")
        _ = await book.count(ScrobbleTurn.song(at: 230, in: songs), offset: 50, length: 220, in: "album", send: { sent.append($0) })
        #expect(sent == ["a", "b"], "the running song counted twice")
    }

    @Test("both music providers ask the one rule and no longer count a song themselves", .needsTheSources)
    func bothProvidersAskTheOneRule() throws {
        // Where each keeps its book and the songs of a title.
        for (name, book, songs) in [("SubsonicProvider.swift", "state.scrobbles", "state.lists.songs"),
                                    ("JellyfinProvider.swift", "scrobbles", "songsByItemId")] {
            let code = SyncContractFenceTests.stripped(try String(
                contentsOf: SourceTree.root.appendingPathComponent("Sources/Providers/\(name)"), encoding: .utf8))
            #expect(code.contains("await \(book).count("), "\(name) no longer counts through the book")
            #expect(code.contains("\(book).starts(itemId, songs: \(songs)[itemId])"), "\(name) does not count a started item again")
            #expect(code.contains("\(book).songs(of: itemId, learned: \(songs)[itemId])"),
                    "\(name) places what plays on the list its pages show")
            #expect(code.contains("takeAccount(server: AppStorageKeys."), "\(name) keeps the book of the account before")
            #expect(!code.contains("lastScrobbledSong"), "\(name) keeps a booking of its own again")
            #expect(!code.contains("$0.start <= currentTime"), "\(name) finds the playing song itself again")
            #expect(!code.contains("try? await client.markPlayed") && !code.contains("try? await client.scrobble"),
                    "\(name) swallows a refused count again")
        }
    }
}
#endif
