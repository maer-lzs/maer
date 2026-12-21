// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The service holds a decoded stock in memory. The lever that clears
/// derived stores removes the FILES, without passing through the
/// service; after it, `stock()` must answer nil until a new fetch,
/// otherwise the page keeps answering for a stock the person deleted
/// and the lever reports a success it did not deliver.
@MainActor
struct CatalogStockServiceHeldTests {
    private let surface = "heldtest-\(UUID().uuidString)"

    private func entry(_ id: String) -> CatalogStockEntry {
        CatalogStockEntry(id: id, title: id, creator: nil, subjects: ["fiction"],
                          downloads: 1, licenseurl: nil, year: nil)
    }

    @Test("after clearing, stock() answers with nil")
    func clearedStockIsGone() async {
        let stock = CatalogStock(surface: surface, takenAt: 1, entries: [entry("a")])
        #expect(CatalogStockStore.shared.save(stock))
        // Held and read BEFORE clearing; the first read loads off the main thread.
        #expect(await CatalogStockService.shared.awaitStock(surface)?.entries.count == 1)
        #expect(CatalogStockService.shared.stock(surface)?.entries.count == 1)
        #expect(CatalogStockService.shared.index(surface) != nil)
        // The lever's path: files go, the service is not told.
        try? FileManager.default.removeItem(at: CatalogStockStore.fileURL(surface: surface))
        #expect(CatalogStockService.shared.stock(surface) == nil)
        #expect(CatalogStockService.shared.index(surface) == nil)
    }

    /// The service's OWN write path, the one every fetch ends in. It
    /// once called itself instead of the store and overflowed the stack
    /// on the first write of a day; with that line this witness does not
    /// return.
    @Test("the write path of the service writes the file and reads it back")
    func serviceWritePathPersists() async {
        let held = CatalogStock(surface: surface, takenAt: 1, entries: [entry("old")])
        #expect(CatalogStockStore.shared.save(held))
        #expect(await CatalogStockService.shared.awaitStock(surface)?.entries.first?.id == "old")
        let fresh = CatalogStock(surface: surface, takenAt: 2, entries: [entry("new"), entry("newer")])
        #expect(CatalogStockService.shared.persist(fresh))
        #expect(FileManager.default.fileExists(atPath: CatalogStockStore.fileURL(surface: surface).path))
        // The held copy did not outlive the file: the read is the new stock.
        #expect(await CatalogStockService.shared.awaitStock(surface)?.entries.map(\.id) == ["new", "newer"])
        #expect(CatalogStockService.shared.stock(surface)?.takenAt == 2)
        try? FileManager.default.removeItem(at: CatalogStockStore.fileURL(surface: surface))
    }

    /// In the gap after a failure, every occasion (a page visit, a start)
    /// sets the state a failure sets. It reads the count of the stock the
    /// service holds, decoded once per session, not the file each time:
    /// the archive audiobooks are 13 MB.
    @Test("an occasion in the gap reads the held stock, not the file each time")
    func theGapReadsTheHeldStock() async {
        let stock = CatalogStock(surface: surface, takenAt: Date().timeIntervalSince1970, entries: [entry("a"), entry("b"), entry("c")])
        #expect(CatalogStockService.shared.persist(stock))
        CatalogStockRetry.none.failed(at: Date()).store(surface: surface)
        defer {
            CatalogStockRetry.none.store(surface: surface)
            try? FileManager.default.removeItem(at: CatalogStockStore.fileURL(surface: surface))
        }
        let before = CatalogStockStore.loads(of: surface)
        for _ in 0..<10 { await CatalogStockService.shared.ensureStock(surface: surface, archiveQuery: "witness") }
        #expect(CatalogStockStore.loads(of: surface) - before <= 1, "ten occasions read the file \(CatalogStockStore.loads(of: surface) - before) times")
        #expect(CatalogStockService.shared.state(surface) == .ready(3))
    }

    @Test("in the gap without a stock, and after the lever removed the file, the surface shows the failure")
    func theGapWithoutAStockFails() async {
        let stock = CatalogStock(surface: surface, takenAt: Date().timeIntervalSince1970, entries: [entry("a")])
        #expect(CatalogStockService.shared.persist(stock))
        #expect(await CatalogStockService.shared.awaitStock(surface) != nil, "the precondition: the stock is held")
        CatalogStockRetry.none.failed(at: Date()).store(surface: surface)
        defer { CatalogStockRetry.none.store(surface: surface) }
        try? FileManager.default.removeItem(at: CatalogStockStore.fileURL(surface: surface))
        await CatalogStockService.shared.ensureStock(surface: surface, archiveQuery: "witness")
        #expect(CatalogStockService.shared.state(surface) == .failed, "the held copy outlived its file")
    }

    @Test("the gap asks the held stock", .needsTheSources)
    func theGapAsksTheHeldStock() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/CatalogStockService.swift"))
        let start = try #require(text.range(of: "        if wait > 0 {"))
        let branch = text[start.upperBound...].prefix(700)
        let end = try #require(branch.range(of: "return"))
        let gap = branch[..<end.lowerBound]
        // The held stock, or its one load under way.
        #expect(gap.contains("awaitStock(surface)"), "the gap does not ask the held stock")
        #expect(!gap.contains("store.load("), "the gap decodes the file")
    }
}
#endif
