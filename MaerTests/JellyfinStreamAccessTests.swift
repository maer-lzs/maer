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
                server.requests.contains { $0.method == "GET" && $0.path.contains("/s2/") && $0.header("Range") != "bytes=0-0" }
            }
        }
        #expect(server.requests.allSatisfy { $0.header("Authorization")?.contains(Self.token) == true }, "a request of the player went without the access")
        #expect(!server.requests.contains { $0.target.contains(Self.token) }, "the token stands in an address")
    }

    /// What stands where the access is gone: the refusal of the server, or
    /// the page of a sign-in in front of it with the status 200.
    nonisolated enum NoAccess: String, CaseIterable, Sendable {
        case refused
        case page = "text/html; charset=utf-8", object = "application/json", document = "application/xml", script = "application/javascript"

        var answer: LoopbackServer.Answer {
            self == .refused ? .status(401) : LoopbackServer.Answer(headers: [("Content-Type", rawValue)], body: Data("<html>Please sign in</html>".utf8))
        }
    }

    @Test("without access a download ends at its first song: the next one is not asked, and what came in its place is not kept", arguments: NoAccess.allCases)
    func aMessageIsNoDownload(_ gone: NoAccess) async throws {
        let server = try await LoopbackServer.start { _ in .answer(gone.answer) }
        defer { server.stop() }
        let folder = try OwnFolder(), own = OwnDefaults()
        let downloader = FileDownloader(identifier: "own-\(UUID().uuidString)", defaults: own.defaults)
        defer { downloader.testEndSession(); own.remove(); folder.remove() }
        let manager = DownloadManager(documents: folder.url, database: folder.database(), downloader: downloader)
        await manager.ensureScanned()
        let album = PlannedQueueTests().title(["s1", "s2"], id: "jf:album:\(UUID().uuidString)")
        await manager.download(item: album, provider: Self.provider(at: server.url().absoluteString), kind: .music)
        guard case .failed = manager.phase[album.id] else {
            Issue.record("the download did not fail: \(String(describing: manager.phase[album.id]))"); return
        }
        #expect(!manager.isDownloaded(itemId: album.id))
        #expect(server.requests.contains { $0.path == "/Audio/s1/universal" }, "the precondition: the first song was asked")
        #expect(!server.requests.contains { $0.path == "/Audio/s2/universal" }, "the next song was asked behind it")
        let kept = folder.file("Downloads/\(DownloadManager.folderName(of: album.id))")
        // bearable, because a folder that is not there holds nothing; one that is there carries its id
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: kept.path)) ?? []).filter { $0 != DownloadManager.idFileName }
        #expect(files.isEmpty, "the message lies there as a song")
    }

    @Test("without access to a song the player leaves it out and plays the next one; a message never reaches the player", .needsAudio, arguments: NoAccess.allCases)
    func aMessageIsNoSong(_ gone: NoAccess) async throws {
        let short = try ShortSound.tone(seconds: 1), long = try ShortSound.tone(seconds: 30)
        let server = try await LoopbackServer.start { request in
            switch request.path {
            case "/Audio/s1/universal": .answer(.file(short, type: "audio/x-caf"))
            case "/Audio/s2/universal": .answer(gone.answer)
            case "/Audio/s3/universal": .answer(.file(long, type: "audio/x-caf"))
            default: .answer(.status(404))
            }
        }
        defer { server.stop() }
        let model = PlayerViewModel(provider: Self.provider(at: server.url().absoluteString),
                                    localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        try await ServerHeaders.$witness.withValue(ServerHeadersWayTests.MemoryKeys().keys()) {
            await model.load(item: PlannedQueueTests().title(["s1", "s2", "s3"], seconds: [1, 1, 30], id: "jf:album:\(UUID().uuidString)"))
            await model._testPlansSettled()
            try #require(model.isMusicItem && model._testQueuedTracks().first == 0, "the precondition: the first song is queued")
            model.player?.volume = 0
            model.play()
            await eventually("the song behind it plays, or playback stops", within: .seconds(30)) { model.placeTrackIndex == 2 || !model.isPlaying }
        }
        #expect(model.isPlaying && model.placeTrackIndex == 2, "it stands at song \(model.placeTrackIndex), playing \(model.isPlaying)")
        #expect(model.sourceHint?.kind == .songSkipped, "the notice says \(String(describing: model.sourceHint?.kind))")
        let streamed = server.requests.filter { $0.method == "GET" && $0.path == "/Audio/s2/universal" && $0.header("Range") != "bytes=0-0" }
        #expect(gone == .refused || streamed.isEmpty, "the message was handed to the player")
    }
}
#endif
