// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import UIKit
@testable import Maer

/// Cold-start crash regression: the MPMediaItemArtwork request handler is
/// invoked by MPNowPlayingInfoCenter on its PRIVATE accessQueue, not the main
/// actor. Under the project's default MainActor isolation an inline closure
/// inherited main-actor isolation, and the Swift 6 runtime isolation check then
/// trapped (EXC_BREAKPOINT / dispatch_assert_queue) on the first cold start with
/// playback. The handler now comes from a factory whose `@Sendable` return type
/// makes the nonisolated contract compile-enforced.
struct NowPlayingArtworkTests {

    @Test("Artwork request handler is nonisolated — invokable off the main actor")
    func artworkRequestHandlerRunsOffMain() async {
        let image = UIImage(systemName: "book.fill") ?? UIImage()
        let handler = PlayerViewModel.artworkRequestHandler(for: image)
        // A main-actor-isolated closure would trip the runtime isolation check
        // when invoked here on a detached task; the @Sendable factory must not.
        let result = await Task.detached { handler(image.size) }.value
        #expect(result === image)
    }

    /// A loaded title whose covers answer when the case lets them.
    @MainActor
    private func loaded() async throws -> PlayerViewModel {
        let server = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: "lock-cover-\(UUID().uuidString)"))
        return model
    }

    @Test("a cover that arrives after the title was left stays off the lock screen", .heldTrack, .ownStores, .ownWidgetFiles)
    @MainActor
    func aCoverAfterTheStopStaysOff() async throws {
        let model = try await loaded()
        defer { if !model.isStopped { model.stop() } }
        let (answers, answer) = AsyncStream<UIImage>.makeStream()
        var ended = false
        model.loadsCover = { _ in
            defer { ended = true }
            for await image in answers { return image }
            return nil
        }
        model.loadArtwork(coverURL: try #require(URL(string: "https://covers.example/a.jpg")))
        model.stop()
        answer.yield(UIImage(systemName: "book.fill") ?? UIImage())
        try #require(await eventually("the cover arrived") { ended })
        // The turns of the main actor in which the load hands its answer on.
        for _ in 0..<20 { await Task.yield() }
        #expect(model.artworkImage == nil, "a title that was left took a cover")
    }

    @Test("a song whose cover does not load does not keep the cover of the song before", .heldTrack, .ownStores, .ownWidgetFiles)
    @MainActor
    func aFailedSongCoverLeavesNoOther() async throws {
        let model = try await loaded()
        defer { model.stop() }
        let first = try #require(URL(string: "https://covers.example/first.jpg"))
        let second = try #require(URL(string: "https://covers.example/second.jpg"))
        model.loadsCover = { $0 == first ? UIImage(systemName: "book.fill") : nil }
        model.loadedArtworkKey = "first"
        model.loadArtwork(coverURL: first)
        try #require(await eventually("the first song's cover shows") { model.artworkImage != nil })
        model.loadedArtworkKey = "second"
        model.loadArtwork(coverURL: second)
        #expect(await eventually("the first song's cover went") { model.artworkImage == nil })
    }
}
#endif
