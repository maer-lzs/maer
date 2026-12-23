// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The cover a server names for its song stays with that server.
@MainActor
struct SongCoverServerSwitchTests {
    nonisolated enum Question: CaseIterable {
        case covers, pool, detail, genre, random

        @MainActor func ask(_ provider: SubsonicProvider) async {
            switch self {
            case .covers: _ = await provider.learnSongCovers(itemIds: ["sub:song:1"])
            case .pool: _ = await provider.songItems(forItemId: "sub:playlist:p")
            case .detail: _ = try? await provider.fetchItemDetail(itemId: "sub:playlist:p")
            case .genre: _ = try? await provider.genreSongs(genre: "Jazz", offset: 0, size: 10)
            case .random: _ = await provider.shuffleLibrarySongItems(limit: 10)
            }
        }
    }

    @Test("an answer that comes after a change of server names no cover for the next server's song", .ownStores, arguments: Question.allCases)
    func aLateAnswerStaysWithItsServer(_ question: Question) async throws {
        let gate = DispatchSemaphore(value: 0)
        let song = #"{"id": "1", "title": "T", "coverArt": "cover-first"}"#
        let answer = #"{"subsonic-response": {"status": "ok", "version": "1.16.1", "song": \#(song), "playlist": {"id": "p", "name": "P", "entry": [\#(song)]}, "songsByGenre": {"song": [\#(song)]}, "randomSongs": {"song": [\#(song)]}}}"#
        let server = try await LoopbackServer.start { _ in
            _ = gate.wait(timeout: .now() + 20)
            // Once open it stays open.
            gate.signal()
            return .answer(.json(answer))
        }
        defer { gate.signal(); server.stop() }
        AppStorageKeys.musicTabEnabledValue = true
        AppStorageKeys.subsonicModes = SourceModes(servesMusic: true, servesAudiobooks: false)
        AppStorageKeys.subsonicEnabledValue = true
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        AppStorageKeys.setSubsonicPassword("geheim-42")
        AppStorageKeys.subsonicServerURLValue = "https://first.example"
        let client = try #require(SubsonicClient(serverURL: server.url().absoluteString, username: "hoerer", password: "geheim-42"))
        let provider = SubsonicProvider(client: client)

        let asking = Task { await question.ask(provider) }
        await eventually("the question is under way") { !server.requests.isEmpty }
        AppStorageKeys.subsonicServerURLValue = "https://next.example"
        provider.reloadConfig()
        try #require(provider.isAvailable, "the precondition: the next server is set up")
        gate.signal()
        await asking.value
        let cover = provider.coverURL(forItemId: "sub:song:1")
        #expect(SubsonicSignInTests.value("id", in: cover) == "1", "the next server is asked for a cover of the former one")
    }
}
#endif
