// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Synchronization
import Testing
@testable import Maer

/// Every song of a music server is asked for the end of its redirects before
/// it is played or loaded. One question that failed is no word about the
/// song: it is asked again before the song is needed, and a download between
/// two songs has the time to ask.
@MainActor
@Suite(.serialized, .ownStores)
struct AskedAgainTests {
    private nonisolated static let signIn = "u=listener&t=0a1b&s=salt&v=1.16.1&c=Maer&f=json"

    /// A source whose addresses carry their sign-in, as a Subsonic client
    /// builds them.
    private final class Songs: AudioProvider {
        let base: URL
        init(base: URL) { self.base = base }
        var providerId: String { "asked-again" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [Maer.LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw ItemNotHere.fileGone }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? {
            URL(string: "\(base.absoluteString)/rest/stream.view?id=\(contentPath)&\(AskedAgainTests.signIn)")
        }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// An album of three songs whose song `lost` got no answer when it was
    /// asked ahead, at a server that answers again.
    private static func album(lost: String, seconds: Double = 1) async throws -> (server: LoopbackServer, model: PlayerViewModel) {
        let tone = try HeaderRedirectMeasureTests.tone()
        let server = try await LoopbackServer.start { request in
            request.query("id") == lost ? .hangUp : .answer(.file(tone, type: "audio/x-caf"))
        }
        let model = PlayerViewModel(provider: Songs(base: server.url()), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let tracks = (0..<3).map {
            ABSAudioTrack(index: $0, startOffset: seconds * Double($0), duration: seconds, contentUrl: "\($0 + 1)", metadata: nil)
        }
        await model.load(item: LibraryItemDetail(
            id: "sub:\(UUID().uuidString)",
            media: LibraryItemMedia(metadata: nil, duration: seconds * 3, chapters: nil, tracks: tracks), userMediaProgress: nil))
        await model._testPlansSettled()
        server.reply { _ in .answer(.file(tone, type: "audio/x-caf")) }
        return (server, model)
    }

    @Test("a song that got no answer when it was asked ahead is asked again with the next song, and joins the queue")
    func theNextSongAsksAgain() async throws {
        try await ServerHeaders.$witness.withValue(MemoryHeaderKeys().keys()) {
            let (server, model) = try await Self.album(lost: "3")
            defer { model.stop(); server.stop() }
            try #require(model._testQueuedTracks() == [0, 1], "the precondition: the third song got no answer")
            model._testPlanWindow(from: 1)
            await model._testPlansSettled()
            #expect(model._testQueuedTracks() == [0, 1, 2], "the queue holds \(model._testQueuedTracks())")
        }
    }

    @Test("a jump builds a queue that asks again for the song behind it")
    func aJumpAsksAgain() async throws {
        try await ServerHeaders.$witness.withValue(MemoryHeaderKeys().keys()) {
            let (server, model) = try await Self.album(lost: "3")
            defer { model.stop(); server.stop() }
            try #require(model._testQueuedTracks() == [0, 1], "the precondition: the third song got no answer")
            await model.seek(to: 1.2, userInitiated: false)
            await model._testPlansSettled()
            #expect(model._testQueuedTracks() == [1, 2], "the queue holds \(model._testQueuedTracks())")
        }
    }

    @Test("music goes on with a song that got no answer once: nothing is left out", .needsAudio)
    func theQueueThatRanOutAsksAgain() async throws {
        try await ServerHeaders.$witness.withValue(MemoryHeaderKeys().keys()) {
            let (server, model) = try await Self.album(lost: "2")
            defer { model.stop(); server.stop() }
            try #require(model._testQueuedTracks() == [0], "the precondition: the second song got no answer")
            model.player?.volume = 0
            model.play()
            await eventually("the queue goes on", within: .seconds(30)) { model.currentTrackIndex > 0 || !model.isPlaying }
            #expect(model.currentTrackIndex == 1, "it stands at song \(model.currentTrackIndex + 1)")
            #expect(model.sourceHint == nil, "it says \(String(describing: model.sourceHint))")
        }
    }

    /// The time a download asks for, and what happened in which order.
    private final class Time: BackgroundWork {
        nonisolated let order = Mutex<[String]>([])
        func begin(_ name: String, expired: @escaping @MainActor () -> Void) -> BackgroundWorkToken {
            order.withLock { $0.append("asked for") }
            return BackgroundWorkToken(raw: 1)
        }
        func end(_ token: BackgroundWorkToken) { order.withLock { $0.append("given back") } }
    }

    /// One download from a server that answers `reply`.
    private static func load(_ reply: @escaping @Sendable (LoopbackServer.Request) -> LoopbackServer.Reply,
                             under time: Time) async throws -> (failure: (any Error)?, isKept: Bool) {
        let server = try await LoopbackServer.start(reply)
        let own = OwnDefaults(), place = FileManager.default.temporaryDirectory.appendingPathComponent("song-\(UUID().uuidString).caf")
        let downloader = FileDownloader(identifier: "own-\(UUID().uuidString)", defaults: own.defaults)
        downloader.backgroundWork = time
        defer { server.stop(); downloader.testEndSession(); own.remove(); try? FileManager.default.removeItem(at: place) }
        let request = URLRequest(url: server.url("/rest/stream.view?id=1&\(signIn)"))
        var failure: (any Error)?
        await ServerHeaders.$witness.withValue(MemoryHeaderKeys().keys()) {
            do {
                try await downloader.download(request: request, to: place, onProgress: { _ in }, onTask: { _ in
                    time.order.withLock { $0.append("transfer") }
                })
            } catch { failure = error }
        }
        return (failure, FileManager.default.fileExists(atPath: place.path))
    }

    @Test("a download asks for time while it asks for the end, and gives it back before the transfer")
    func aDownloadHasTheTimeToAsk() async throws {
        let time = Time(), sound = Data(repeating: 7, count: 4096)
        let loaded = try await Self.load({ _ in .answer(.file(sound, type: "audio/x-caf")) }, under: time)
        #expect(loaded.failure == nil && loaded.isKept, "\(String(describing: loaded.failure))")
        #expect(time.order.withLock { $0 } == ["asked for", "given back", "transfer"])
        let lost = Time()
        let refused = try await Self.load({ _ in .hangUp }, under: lost)
        #expect(refused.failure != nil && !refused.isKept)
        #expect(lost.order.withLock { $0 } == ["asked for", "given back"], "a question that failed keeps its time")
    }

    @Test("a page the own server leads a song to is no download")
    func aPageAtTheOwnServerIsNoSong() async throws {
        let loaded = try await Self.load({ request in
            request.path.hasPrefix("/rest/") ? .answer(.redirect(to: "/login"))
                : .answer(.file(Data("<html>sign in</html>".utf8), type: "text/html"))
        }, under: Time())
        #expect(loaded.failure is NoSoundError, "it ends with \(String(describing: loaded.failure))")
        #expect(!loaded.isKept, "the page was kept as a song")
    }
}
#endif
