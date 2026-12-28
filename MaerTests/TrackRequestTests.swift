// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Testing
@testable import Maer

/// What the queue does with one track, asked once: a local file, a stream
/// with its address and headers, or a wait for the plan or the sign-in.
struct TrackRequestTests {
    /// A source of streams that counts how often a sign-in is asked for.
    @MainActor
    final class CountingSource: AudioProvider {
        private(set) var asks = 0
        /// Held: a queue drops a track that failed, and the case counts them.
        let track: String
        init(track: String) { self.track = track }
        func streamAuthHeaders(forItemId itemId: String, to url: URL) -> [String: String]? {
            asks += 1
            return [:]
        }
        var providerId: String { "counting" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw URLError(.unsupportedURL) }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { URL(string: "\(track)?\(contentPath)") }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// A track beyond the ones planned ahead costs two asks: whether its
    /// stream needs a plan, and the one its request is made of. The item is
    /// built from that request and asks nothing again, or a sign-in that
    /// changed between two asks would stand in a stream decided without it.
    @Test("the queue asks a track's sign-in once and builds the item from that answer", .heldTrack, .ownStores)
    @MainActor
    func theQueueAsksTheSignInOnce() async throws {
        let track = try HeldTrack.address()
        func asks(tracks count: Int) async -> Int {
            let source = CountingSource(track: track)
            let tracks = (0..<count).map {
                ABSAudioTrack(index: $0, startOffset: Double($0) * 60, duration: 60, contentUrl: "\($0).mp3", metadata: nil)
            }
            let media = LibraryItemMedia(metadata: nil, duration: Double(count) * 60, chapters: nil, tracks: tracks)
            let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            await model.load(item: LibraryItemDetail(id: "asks-\(UUID().uuidString)", media: media, userMediaProgress: nil))
            let asked = source.asks
            #expect(model.player?.items().count == count, "the precondition: every track stands in the queue")
            model.stop()
            return asked
        }
        let ahead = StreamPlanner.tracksAhead + 1
        let one = await asks(tracks: ahead + 1), two = await asks(tracks: ahead + 2)
        #expect(two - one == 2, "a further track asks \(two - one) times")
    }

    private let stream = URL(string: "https://host.example/track.mp3")!
    private let end = URL(string: "https://cdn.example/track.mp3")!
    private let file = URL(fileURLWithPath: "/tmp/track.mp3")
    private let signIn = ["Authorization": "Bearer t"]

    @Test("the rule of one track: a file, a stream at its address or at its plan's end, a wait for the plan or the sign-in")
    func theRule() {
        #expect(TrackRequest.of(url: nil, headers: nil, serverNeedsPlan: false, plan: nil) == .noAddress)
        #expect(TrackRequest.of(url: file, headers: [:], serverNeedsPlan: false, plan: nil) == .local(file))
        #expect(TrackRequest.of(url: stream, headers: [:], serverNeedsPlan: false, plan: nil) == .stream(stream, headers: [:]),
                "a stream without headers is asked at its address")
        #expect(TrackRequest.of(url: stream, headers: nil, serverNeedsPlan: false, plan: nil) == .waitsForSignIn)
        #expect(TrackRequest.of(url: stream, headers: signIn, serverNeedsPlan: false, plan: nil) == .planNotAsked(signInReadable: true),
                "a sign-in needs a plan")
        let song = URL(string: "https://host.example/rest/stream.view?id=1&u=a&t=b&s=c")!
        #expect(TrackRequest.of(url: song, headers: [:], serverNeedsPlan: false, plan: nil) == .planNotAsked(signInReadable: true),
                "a sign-in in the address needs a plan")
        #expect(TrackRequest.of(url: song, headers: [:], serverNeedsPlan: false, plan: .refused(.http(302))) == .refused(.http(302)))
        #expect(TrackRequest.of(url: stream, headers: signIn, serverNeedsPlan: false, plan: .waiting)
                == .waitsForPlan(unanswered: false, signInReadable: true))
        #expect(TrackRequest.of(url: stream, headers: nil, serverNeedsPlan: true, plan: .unanswered)
                == .waitsForPlan(unanswered: true, signInReadable: false), "the wait carries the sign-in it could not read")
        #expect(TrackRequest.of(url: stream, headers: signIn, serverNeedsPlan: false, plan: .plain) == .stream(stream, headers: signIn))
        #expect(TrackRequest.of(url: stream, headers: signIn, serverNeedsPlan: true, plan: .resolved(end, headers: ["X": "y"]))
                == .stream(end, headers: ["X": "y"]), "a resolved plan asks its end with its headers")
        #expect(TrackRequest.of(url: stream, headers: nil, serverNeedsPlan: true, plan: .resolved(end, headers: ["X": "y"]))
                == .waitsForSignIn, "a plan does not stand in for a sign-in that cannot be read")
    }
}
#endif
