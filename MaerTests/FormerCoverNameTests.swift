// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import UIKit
@testable import Maer

/// An Audiobookshelf cover is asked unscaled (`raw`), so its file name
/// changed. A downloaded book keeps its old cover under the former name:
/// offline it shows that one until the unscaled one has come, the network
/// gate still asks for the new one, and the sweep keeps the old file while
/// today's name has no kept cover.
@MainActor
struct FormerCoverNameTests {
    /// A square of `side` pixels (scale 1, so the pixel count tells the files apart).
    private func png(_ side: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.pngData { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    private func address(_ tag: String, raw: Bool) -> URL {
        URL(string: "https://abs.example.lan/api/items/li_\(tag)/cover?\(raw ? "raw=1&" : "")token=tok")!
    }

    private func pixels(_ image: UIImage?) -> CGFloat? {
        image.map { $0.size.width * $0.scale }
    }

    @Test("the former names of an Audiobookshelf cover: the name by address, then the name of the address without raw")
    func theFormerNameIsTheNameWithoutRaw() throws {
        let tag = UUID().uuidString
        let own = try OwnFolder()
        defer { own.remove() }
        let cache = ImageCache(root: own.url)
        #expect(cache.formerNames(for: address(tag, raw: true))
                == [ImageCache.addressName(for: address(tag, raw: true)), ImageCache.addressName(for: address(tag, raw: false))])
        #expect(cache.formerNames(for: address(tag, raw: false)) == [ImageCache.addressName(for: address(tag, raw: false))])
        #expect(cache.formerNames(for: URL(string: "https://nd.example.lan/rest/getCoverArt?id=al-1&raw=1")!).isEmpty)
    }

    @Test("offline: old file there, new one not, the old image comes; the network gate does not see it")
    func theOldCoverAnswersWhenNoNewOneStands() async throws {
        let tag = UUID().uuidString
        let url = address(tag, raw: true)
        let own = try OwnFolder()
        defer { own.remove() }
        let cache = ImageCache(root: own.url)
        let former = try #require(cache.formerNames(for: url).first)
        #expect(cache.testPlacePersistent(png(64), named: former), "the precondition: the old cover is kept")
        #expect(!cache.testIsPersistent(url), "the precondition: nothing under today's name")
        #expect(pixels(await cache.image(for: url)) == 64)
        #expect(await cache.thumbnail(for: url) != nil)
        #expect(await cache.image(for: url, allowKept: false) == nil, "the network gate took the old cover")
        #expect(await cache.thumbnail(for: url, maxPixelSize: 400, allowKept: false) == nil,
                "the network gate took the old cover")
    }

    @Test("both files there: the new image comes")
    func theNewCoverWinsOverTheOld() async throws {
        let tag = UUID().uuidString
        let url = address(tag, raw: true)
        let own = try OwnFolder()
        defer { own.remove() }
        let cache = ImageCache(root: own.url)
        let former = try #require(cache.formerNames(for: url).first)
        #expect(cache.testPlacePersistent(png(64), named: former))
        #expect(cache.testPlacePersistent(png(32), for: url))
        #expect(pixels(await cache.image(for: url)) == 32)
    }

    @Test("the sweep keeps the former name until today's is protected")
    func theSweepKeepsTheFormerNameUntilTodaysIsKept() {
        let formers = ["today": ["former"]]
        #expect(ImageCache.keptFormerNames(formers, persistent: ["former"]) == ["former"])
        #expect(ImageCache.keptFormerNames(formers, persistent: ["former", "today"]).isEmpty)
        let moves = ImageCache.tierMoves(persistent: ["former"], cache: [],
                                         active: Set(["today"]).union(ImageCache.keptFormerNames(formers, persistent: ["former"])),
                                         knowsAll: true)
        #expect(moves.isEmpty, "the sweep moved the old cover of a download down")
    }

    @Test("a sweep over the downloads leaves the cover under its former name, until today's stands")
    func theSweepCountsTheFormerNames() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let cache = ImageCache(root: own.url)
        let url = address("book", raw: true)
        // The last former name: the address without raw.
        let former = try #require(cache.formerNames(for: url).last)
        let orphan = cache.testKey(for: address("gone", raw: true))
        for name in [former, orphan] { #expect(cache.testPlacePersistent(png(64), named: name)) }
        await cache.performMaintenance(activeCoverURLs: [url], knowsAll: true).value
        #expect(cache.testIsPersistent(named: former), "the sweep took the old cover of a download down")
        #expect(!cache.testIsPersistent(named: orphan), "the sweep moved nothing, so it proves nothing")

        #expect(cache.testPlacePersistent(png(32), for: url))
        await cache.performMaintenance(activeCoverURLs: [url], knowsAll: true).value
        #expect(!cache.testIsPersistent(named: former), "the old cover stays beside today's for good")
        #expect(cache.testIsPersistent(url), "today's cover of a download went down")
    }
}
#endif
