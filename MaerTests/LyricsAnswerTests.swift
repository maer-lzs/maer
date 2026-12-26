// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Whether a song has lyrics is said by its server alone: an answer without
/// lyrics is kept, no answer is none.
@MainActor
struct LyricsAnswerTests {
    private static let line = "One line"

    private static func service(_ provider: any MusicProvider, _ folder: OwnFolder) -> LyricsService {
        LyricsService(askServer: { _, songId in try await provider.lyrics(songId: songId) }, isConnected: { true }, folder: folder.url)
    }

    /// Without artist and title only the server is asked.
    private static func text(_ service: LyricsService) async -> [String]? {
        await service.lyrics(songId: "s1", itemId: "song", artist: nil, title: nil, duration: 60)?.lines.map(\.text)
    }

    @Test("a server that does not answer is asked again for the lyrics, and then they show", .ownStores)
    func aFailureIsNoAnswer() async throws {
        let sub = try await SubsonicStand.start([
            "getLyricsBySongId": #""lyricsList": {"structuredLyrics": [{"synced": false, "line": [{"value": "One line"}]}]}"#])
        let jf = try await JellyfinStand.start(["/Audio/s1/Lyrics": #"{"Lyrics": [{"Text": "One line"}]}"#])
        defer { sub.stop(); jf.stop() }
        let servers: [(any MusicProvider, (Bool) -> Void)] = [
            (sub.provider, { sub.block("getLyricsBySongId", $0) }), (jf.provider, { jf.block("/Audio/s1/Lyrics", $0) }),
        ]
        for (provider, block) in servers {
            let own = try OwnFolder()
            defer { own.remove() }
            let service = Self.service(provider, own)
            block(true)
            #expect(await Self.text(service) == nil)
            block(false)
            #expect(await Self.text(service) == [Self.line], "\(provider.providerId): no answer was kept as a song without lyrics")
        }
    }

    @Test("a server that names no lyrics is asked once: an empty answer, a song it does not know", .ownStores)
    func aNoIsKept() async throws {
        let empty = try await SubsonicStand.start(), unknown = try await SubsonicStand.start(), jf = try await JellyfinStand.start()
        defer { empty.stop(); unknown.stop(); jf.stop() }
        unknown.refuse("getLyricsBySongId")
        let servers: [(any MusicProvider, () -> Int)] = [
            (empty.provider, { empty.asked("getLyricsBySongId").count }), (unknown.provider, { unknown.asked("getLyricsBySongId").count }),
            (jf.provider, { jf.server.requests.filter { $0.path == "/Audio/s1/Lyrics" }.count }),
        ]
        for (index, (provider, asked)) in servers.enumerated() {
            let own = try OwnFolder()
            defer { own.remove() }
            let service = Self.service(provider, own)
            #expect(await Self.text(service) == nil)
            #expect(await Self.text(service) == nil)
            #expect(asked() == 1, "server \(index): its no was not kept")
        }
    }

    /// Every round opens the service anew, as after a restart of the app.
    /// Without artist and title the open service has nothing to be asked with.
    @Test("the server's no for a song without artist and title holds after a restart while the online lookup is on; one from before the switch does not",
          .ownStores, arguments: [true, false])
    func aNoWithoutNamesHolds(lookupWasOn: Bool) async throws {
        let stand = try await SubsonicStand.start(), own = try OwnFolder()
        defer { stand.stop(); own.remove() }
        AppStorageKeys.musicLyricsOnlineLookupValue = lookupWasOn
        #expect(await Self.text(Self.service(stand.provider, own)) == nil)
        await eventually("the no lies on the device") {
            // bearable, because a folder that does not read yet is asked again
            (try? FileManager.default.contentsOfDirectory(atPath: own.url.path))?.contains { $0.hasSuffix(".json") } == true
        }
        AppStorageKeys.musicLyricsOnlineLookupValue = true
        #expect(await Self.text(Self.service(stand.provider, own)) == nil)
        #expect(stand.asked("getLyricsBySongId").count == (lookupWasOn ? 1 : 2))
    }

    @Test("a source without a sign-in says nothing about a song's lyrics", .ownStores)
    func withoutASignInNothingIsSaid() async throws {
        let sub = try await SubsonicStand.start(), jf = try await JellyfinStand.start()
        defer { sub.stop(); jf.stop() }
        // The settings of this case name no server.
        sub.provider.reloadConfig()
        jf.provider.reloadConfig()
        await #expect(throws: (any Error).self) { _ = try await sub.provider.lyrics(songId: "s1") }
        await #expect(throws: (any Error).self) { _ = try await jf.provider.lyrics(songId: "s1") }
    }
}
#endif
