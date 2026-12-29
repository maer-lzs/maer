// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
import UIKit
@testable import Maer

/// The large covers on the page of an author or a series: which address a
/// cell asks (`BookGridCell.cover`), and what stands there until it answers
/// (`Artwork.standIn`).
@MainActor
struct ShelfCoverTests {
    @Test("a large cell asks the large cover and keeps the grid's as its stand-in, a cell of the grid asks the small one alone")
    func theAddressOfACell() throws {
        let small = try #require(URL(string: "https://books.example/small")), large = try #require(URL(string: "https://books.example/large"))
        var router = ItemRouter.empty
        router.coverURL = { _ in small }
        router.largeCoverURL = { _ in large }
        let shelf = BookGridCell.cover(of: "book", isLarge: true, router: router)
        #expect(shelf.url == large)
        #expect(shelf.held == small)
        let grid = BookGridCell.cover(of: "book", isLarge: false, router: router)
        #expect(grid.url == small)
        #expect(grid.held == nil)
        router.largeCoverURL = { _ in nil }
        #expect(BookGridCell.cover(of: "book", isLarge: true, router: router).url == small, "a source without a large form keeps its cover")
    }

    @Test("the small cover on the device stands in for a large one that is not there, and leaves the place to one that is")
    func theStandIn() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let tiers = ImageCache(root: folder.url)
        let small = try #require(URL(string: "https://books.example/api/items/one/cover?width=400"))
        let large = try #require(URL(string: "https://books.example/api/items/one/cover?raw=1"))
        let data = try #require(UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { $0.fill(CGRect(x: 0, y: 0, width: 40, height: 40)) }.pngData())
        await Artwork.$testTiers.withValue(tiers) {
            #expect(await Artwork.standIn(for: large, held: small) == nil, "nothing is held")
            await Artwork.persist(small, data: data)
            await Artwork.settleDisk()
            #expect(await Artwork.standIn(for: large, held: small) != nil)
            #expect(await Artwork.standIn(for: large, held: nil) == nil)
            await Artwork.persist(large, data: data)
            await Artwork.settleDisk()
            #expect(await Artwork.standIn(for: large, held: small) == nil, "the large one is on the device")
        }
    }
}
#endif
