// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import UIKit
import os
@testable import Maer

/// A fetched cover is held and stored at display size, never as its
/// original: a 3000 px cover is 36 MB decoded. A cell gets a picture at the
/// size it asked for, and memory pressure releases the full covers.
@MainActor
struct CoverMemoryTests {
    private func png(_ side: Int) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return format
        }()).pngData { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    private func pixels(_ image: UIImage) -> Int {
        Int(max(image.size.width, image.size.height) * image.scale)
    }

    @Test("a large cover is brought to display size before it is held, a small one stays")
    func aLargeCoverIsReducedBeforeItIsHeld() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let limit = ImageCache(root: own.url).displayPixelSize
        let (large, largeBytes) = try #require(try await ImageCache.displaySized(png(3000), maxPixelSize: limit))
        #expect(CGFloat(pixels(large)) <= limit, "held at display size: \(pixels(large)) for \(limit)")
        let stored = try #require(UIImage(data: largeBytes))
        #expect(CGFloat(pixels(stored)) <= limit, "the bytes kept are the reduced cover")
        let small = png(300)
        let (kept, keptBytes) = try #require(try await ImageCache.displaySized(small, maxPixelSize: limit))
        #expect(pixels(kept) == 300 && keptBytes == small, "a cover under the size stays as it came")
    }

    /// A cell that asked for a thumbnail gets one from a fresh fetch, not
    /// the cover at display size.
    @Test("a freshly loaded cover reaches a cell at the size it asks for")
    func aFreshCoverReachesACellAtItsSize() async throws {
        let (display, _) = try #require(try await ImageCache.displaySized(png(3000), maxPixelSize: 2000))
        let thumb = await ImageCache.reduced(display, maxPixelSize: 400)
        #expect(pixels(thumb) == 400, "the cell's size: \(pixels(thumb))")
        let small = try #require(UIImage(data: png(300)))
        #expect(await ImageCache.reduced(small, maxPixelSize: 400) === small, "a picture already as small stays")
    }

    /// Runs `body` with a server of its own and with an image door whose
    /// cache lies in a folder of its own.
    private func atTheDoor(_ reply: @escaping @Sendable (LoopbackServer.Request) -> LoopbackServer.Reply,
                           _ body: (LoopbackServer, ImageCache) async throws -> Void) async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let server = try await LoopbackServer.start(reply)
        defer { server.stop() }
        let cache = ImageCache(root: own.url)
        try await Artwork.$testTiers.withValue(cache) {
            try await Artwork.$testRetryPause.withValue(0) { try await body(server, cache) }
        }
    }

    @Test("the image door gives a preview cell a preview after the network")
    func theDoorSizesTheNetworkAnswer() async throws {
        let picture = png(1200)
        try await atTheDoor({ _ in .answer(.file(picture, type: "image/png")) }) { server, _ in
            let answer = try #require(await Artwork.image(for: server.url("/first.png"), thumbnail: 100))
            #expect(answer.pot == "net", "the precondition: the network answered")
            #expect(pixels(answer.image) == 100)
        }
    }

    @Test("the second attempt of the image door gives a preview cell a preview too")
    func theDoorSizesTheSecondAnswer() async throws {
        let picture = png(1200)
        let asked = OSAllocatedUnfairLock(initialState: 0)
        try await atTheDoor({ _ in
            let count = asked.withLock { count in
                count += 1
                return count
            }
            return .answer(.file(count == 1 ? Data("no picture".utf8) : picture, type: "image/png"))
        }) { server, _ in
            let answer = try #require(await Artwork.image(for: server.url("/second.png"), thumbnail: 100))
            #expect(answer.pot == "net2", "the precondition: the second attempt answered")
            #expect(pixels(answer.image) == 100)
        }
    }

    /// Memory pressure releases the full covers and leaves the thumbnails,
    /// so the cells on screen stay warm. The system's own notification, as
    /// the device sends it.
    @Test("memory pressure releases the large covers, the previews stay warm")
    func memoryPressureReleasesTheFullCovers() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let cache = ImageCache(root: own.url)
        let url = URL(string: "https://covers.example.invalid/pressure-\(UUID().uuidString).png")!
        let (shown, kept) = try #require(try await ImageCache.displaySized(png(600), maxPixelSize: cache.displayPixelSize))
        cache.set(shown, data: kept, for: url, startedAt: cache.invalidationCount(for: url))
        // A thumbnail is read from disk, once the write of `set` landed.
        await cache.testDiskSettled(url)
        _ = await cache.thumbnail(for: url)
        #expect(cache.holdsFullCover(for: url), "the precondition: the cover stands in memory")
        #expect(cache.cachedThumbnail(for: url) != nil, "the precondition: the thumbnail is warm")
        let releases = cache.fullCoverReleases
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        #expect(cache.fullCoverReleases == releases + 1, "the pressure reached the cache")
        #expect(!cache.holdsFullCover(for: url), "the full cover is released")
        #expect(cache.cachedThumbnail(for: url) != nil, "the pressure took the thumbnail too")
    }

    /// The one network path reduces before it stores and hands on: the
    /// picture in memory, the bytes on the disk and the picture returned are
    /// the reduced cover.
    @Test("the network path stores only the reduced version and passes on only that")
    func theNetworkPathHoldsTheReducedCover() async throws {
        let picture = png(3000)
        try await atTheDoor({ _ in .answer(.file(picture, type: "image/png")) }) { server, cache in
            let url = server.url("/large.png")
            let limit = cache.displayPixelSize
            let answer = try #require(await Artwork.image(for: url))
            #expect(answer.pot == "net", "the precondition: the network answered")
            #expect(CGFloat(pixels(answer.image)) <= limit, "it hands on \(pixels(answer.image)) px")
            #expect(cache.holdsFullCover(for: url))
            let held = try #require(await cache.image(for: url))
            #expect(CGFloat(pixels(held)) <= limit, "it holds \(pixels(held)) px")
            await cache.testDiskSettled(url)
            let stored = try #require(cache.testCacheBytes(url).flatMap { UIImage(data: $0) })
            #expect(CGFloat(pixels(stored)) <= limit, "it stores \(pixels(stored)) px")
        }
    }
}
#endif
