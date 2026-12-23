// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
import UIKit
@testable import Maer

/// The drawn cover of a Musopen recording is a cover like any other: it has
/// an address, the door of the covers draws what the address names, and so
/// the mini player, rows, lists and their collages, the lock screen,
/// CarPlay and the widget show it where they show any cover.
@MainActor
struct DrawnCoverTests {
    @Test("the address carries title and composer and reads back; any other address is not drawn")
    func addressReadsBack() throws {
        let url = DrawnCover.url(title: "La Traviata: Prelude", composer: "Giuseppe Verdi")
        let parts = try #require(DrawnCover.parts(of: url))
        #expect(parts.title == "La Traviata: Prelude" && parts.composer == "Giuseppe Verdi")
        #expect(DrawnCover.parts(of: DrawnCover.url(title: "Étude & Fugue?", composer: nil))?.title == "Étude & Fugue?")
        #expect(DrawnCover.parts(of: URL(string: "https://upload.wikimedia.org/x.jpg")!) == nil)
    }

    @Test("a recording's cover address is its drawn address, from the title and the artist the provider knows")
    func providerNamesTheDrawnAddress() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("drawn-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = FreeCatalogProvider(ablage: Ablage(directory: directory))
        let recording = MusopenCatalog.Recording(pageId: 424242, title: "File:Verdi - La Traviata - Prelude.ogg",
                                                 artistHTML: "Giuseppe Verdi", duration: 200,
                                                 licence: .publicDomain, audioURL: URL(string: "https://upload.wikimedia.org/a.ogg")!,
                                                 pageURL: nil)
        let item = try #require(provider.remember(recording: recording))
        let url = try #require(provider.coverURL(forItemId: item.id))
        #expect(DrawnCover.parts(of: url)?.composer == "Giuseppe Verdi", "\(url)")
        #expect(provider.largeCoverURL(forItemId: item.id) == url)
    }

    /// The colour of one pixel of a picture as sRGB, 0 to 1.
    private func pixel(_ image: UIImage, x: Int, y: Int) -> [Double] {
        guard let cg = image.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return [] }
        let perPixel = cg.bitsPerPixel / 8
        let offset = y * cg.bytesPerRow + x * perPixel
        return (0..<3).map { Double(bytes[offset + $0]) / 255 }
    }

    @Test("on the rendered picture of every composer of the stock the two corners stand apart in colour")
    func renderedCornersStandApart() throws {
        let side = Int(DrawnCoverRenderer.side)
        for name in MusopenCoverArtTests.composers {
            let data = try #require(DrawnCoverRenderer.jpeg(for: DrawnCover.url(title: "", composer: name)))
            let image = try #require(UIImage(data: data))
            let near = pixel(image, x: 4, y: 4), far = pixel(image, x: side - 5, y: side - 5)
            #expect(near.count == 3 && far.count == 3, "\(name): no pixels read")
            guard near.count == 3, far.count == 3 else { continue }
            // The far corner lies under the darkened letter; the two still stand apart.
            #expect(MusopenCoverArt.distance(near, far) >= 0.15, "\(name): \(near) against \(far)")
        }
    }

    @Test("the door draws the address into a square picture of the large cover's size")
    func theDoorDraws() async throws {
        let url = DrawnCover.url(title: "Symphony No. 5", composer: "Ludwig van Beethoven")
        let (data, http) = try await Artwork.bytes(from: url)
        #expect(http == nil)
        let image = try #require(UIImage(data: data))
        #expect(image.size.width == DrawnCoverRenderer.side && image.size.height == DrawnCoverRenderer.side)
    }

    /// The image cache keeps a cover smaller than its full size with the
    /// bytes as they came: a drawn PNG lay there at about 500 KB, ten times
    /// a fetched cover, under a disk budget of 150 to 500 MB. As JPEG 0.9,
    /// the form the cache writes for every reduced cover, it is about
    /// 50 KB (measured on ten covers, PSNR 43 dB against the PNG).
    @Test("a drawn cover is a JPEG well under 100 KB")
    func theDrawnCoverIsAJPEG() async throws {
        let url = DrawnCover.url(title: "Nocturne Op. 9", composer: "Ludwig van Beethoven")
        let (data, _) = try await Artwork.bytes(from: url)
        #expect(Array(data.prefix(3)) == [0xFF, 0xD8, 0xFF], "not a JPEG")
        #expect(data.count < 100_000, "\(data.count) bytes")
    }

    @Test("the new drawing takes a new address: version 4")
    func theVersionMoves() {
        let url = DrawnCover.url(title: "Nocturne Op. 9", composer: "Ludwig van Beethoven")
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value == "4")
    }

    /// The same cover under a former address of the drawing.
    private func former(_ url: URL, version: String) throws -> URL {
        var parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        parts.queryItems = parts.queryItems?.map { $0.name == "v" ? URLQueryItem(name: "v", value: version) : $0 }
        return try #require(parts.url)
    }

    /// A cover drawn anew does not leave its former picture beside it: the
    /// cache drops the same cover under the former addresses of the drawing
    /// once the new one is drawn.
    @Test("drawing a cover anew drops its former picture from the cache")
    func theFormerPictureGoes() async throws {
        let url = DrawnCover.url(title: "Ballade No. 1", composer: "Frédéric Chopin")
        let old = try former(url, version: "3")
        let neighbour = try former(DrawnCover.url(title: "Ballade No. 2", composer: "Frédéric Chopin"), version: "3")
        let own = try OwnFolder()
        defer { own.remove() }
        let cache = ImageCache(root: own.url)
        for address in [old, neighbour] {
            #expect(cache.testPlaceInCache(Data(repeating: 1, count: 1_000), for: address), "the precondition: a former picture lies there")
            #expect(cache.testIsInCache(named: cache.testKey(for: address)))
        }
        _ = try await Artwork.$testTiers.withValue(cache) { try await Artwork.bytes(from: url) }
        #expect(!cache.testIsInCache(named: cache.testKey(for: old)), "the former picture lies beside the new one")
        #expect(cache.testIsInCache(named: cache.testKey(for: neighbour)), "the picture of another title went too")
    }
}
#endif
