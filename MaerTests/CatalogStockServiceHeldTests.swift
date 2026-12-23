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
    /// The count of reads (`CatalogStockStore.loads`) is kept per name for
    /// the whole process, so the name is this case's own.
    private let surface = "heldtest-\(UUID().uuidString)"

    private func stock(_ ids: [String], takenAt: Double = 1) -> CatalogStock {
        OwnStockService.stock(surface, ids, takenAt: takenAt)
    }

    @Test("after clearing, stock() answers with nil")
    func clearedStockIsGone() async throws {
        let own = try OwnStockService()
        defer { own.remove() }
        #expect(own.store.save(stock(["a"])))
        // Held and read BEFORE clearing; the first read loads off the main thread.
        #expect(own.service.read(surface) == .loading)
        #expect(await own.service.awaitStock(surface)?.entries.count == 1)
        #expect(own.service.stock(surface)?.entries.count == 1)
        #expect(own.service.index(surface) != nil)
        // The lever's path: files go, the service is not told.
        #expect(own.store.clear() == 1)
        #expect(own.service.stock(surface) == nil)
        #expect(own.service.index(surface) == nil)
        #expect(own.service.read(surface) == .none)
    }

    /// The service's OWN write path, the one every fetch ends in. It
    /// once called itself instead of the store and overflowed the stack
    /// on the first write of a day; with that line this witness does not
    /// return.
    @Test("the write path of the service writes the file and reads it back")
    func serviceWritePathPersists() async throws {
        let own = try OwnStockService()
        defer { own.remove() }
        #expect(own.store.save(stock(["old"])))
        #expect(await own.service.awaitStock(surface)?.entries.first?.id == "old")
        #expect(own.service.persist(stock(["new", "newer"], takenAt: 2)))
        #expect(own.store.load(surface: surface)?.entries.map(\.id) == ["new", "newer"], "the file is not the fresh stock")
        // The held copy did not outlive the file: the read is the new stock.
        #expect(await own.service.awaitStock(surface)?.entries.map(\.id) == ["new", "newer"])
        #expect(own.service.stock(surface)?.takenAt == 2)
    }

    /// In the gap after a failure, every occasion (a page visit, a start)
    /// sets the state a failure sets. It reads the count of the stock the
    /// service holds, decoded once per session, not the file each time:
    /// the archive audiobooks are 13 MB.
    @Test("an occasion in the gap reads the held stock, not the file each time")
    func theGapReadsTheHeldStock() async throws {
        let own = try OwnStockService()
        defer { own.remove() }
        #expect(own.service.persist(stock(["a", "b", "c"])))
        CatalogStockRetry.none.failed(at: own.clock.now).store(surface: surface, defaults: own.settings.defaults)
        let before = CatalogStockStore.loads(of: surface)
        for _ in 0..<10 { await own.service.ensureStock(surface: surface, archiveQuery: "witness") }
        #expect(CatalogStockStore.loads(of: surface) - before == 1, "ten occasions read the file \(CatalogStockStore.loads(of: surface) - before) times")
        #expect(own.service.state(surface) == .ready(3))
        #expect(own.wire.questions.isEmpty, "an occasion in the gap asked the network")
    }

    @Test("in the gap without a stock, and after the lever removed the file, the surface shows the failure")
    func theGapWithoutAStockFails() async throws {
        let own = try OwnStockService()
        defer { own.remove() }
        #expect(own.service.persist(stock(["a"])))
        #expect(await own.service.awaitStock(surface) != nil, "the precondition: the stock is held")
        CatalogStockRetry.none.failed(at: own.clock.now).store(surface: surface, defaults: own.settings.defaults)
        #expect(own.store.clear() == 1)
        await own.service.ensureStock(surface: surface, archiveQuery: "witness")
        #expect(own.service.state(surface) == .failed, "the held copy outlived its file")
    }
}
#endif
