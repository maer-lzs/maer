// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Testing
@testable import Maer

/// The token of a Jellyfin server goes to a stream and a download as the
/// header of their requests, and stands in no address of theirs.
@Suite(.ownStores, .serialized) @MainActor
struct JellyfinStreamAccessTests {
    nonisolated private static let token = "stream-token"

    private static func provider(at address: String) -> JellyfinProvider {
        JellyfinProvider(client: JellyfinClient(serverURL: address, username: "hoerer", password: nil,
                                                deviceId: "device-stream", accessToken: Secret(token), userId: "u"))
    }

    @Test("the address of a stream names no token, the header goes to the own server only")
    func theTokenStaysOutOfTheAddress() throws {
        let provider = Self.provider(at: "https://jf.example/music")
        let address = try #require(provider.streamURL(forContentPath: "s1"))
        #expect(!address.absoluteString.contains(Self.token), "the token stands in the address")
        #expect(address.path == "/music/Audio/s1/universal")
        let asked: any AudioProvider = provider
        #expect(asked.streamAuthHeaders(forItemId: "jf:song:s1", to: address)?["Authorization"]?.contains(Self.token) == true,
                "the stream is asked without its access")
        for other in ["https://cdn.example/s1.mp3", "http://jf.example/s1.mp3"] {
            let url = try #require(URL(string: other))
            #expect(asked.streamAuthHeaders(forItemId: "jf:song:s1", to: url) == [:], "the token goes to \(other)")
        }
    }

    @Test("the player asks every track of the queue, also behind a jump, with the header", .needsAudio)
    func thePlayerSendsTheHeader() async throws {
        let tone = try HeaderRedirectMeasureTests.tone()
        let server = try await LoopbackServer.start { request in
            request.header("Authorization")?.contains(Self.token) == true ? .answer(.file(tone, type: "audio/x-caf")) : .answer(.status(401))
        }
        defer { server.stop() }
        let model = PlayerViewModel(provider: Self.provider(at: server.url().absoluteString),
                                    localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await ServerHeaders.$witness.withValue(ServerHeadersWayTests.MemoryKeys().keys()) {
            await model.load(item: PlannedQueueTests().title(["s1", "s2"]))
            await model._testPlansSettled()
            #expect(model._testQueuedTracks() == [0, 1], "the precondition: both tracks stand in the queue")
            model.player?.volume = 0
            model.play()
            await model.seek(to: 1.5, userInitiated: false)
            await eventually("the second track is streamed", within: .seconds(30)) {
                server.requests.contains { $0.path.contains("/s2/") && $0.header("Range") != "bytes=0-0" }
            }
        }
        #expect(server.requests.allSatisfy { $0.header("Authorization")?.contains(Self.token) == true }, "a request of the player went without the access")
        #expect(!server.requests.contains { $0.target.contains(Self.token) }, "the token stands in an address")
    }
}
#endif
