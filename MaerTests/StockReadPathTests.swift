// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import os
import Testing
@testable import Maer

/// The read of a stock file runs beside the main thread, so it writes
/// nothing: it hands back what it found to heal or to set aside, and the
/// service writes that on the main thread, only while no write came in
/// between.
@MainActor
@Suite(.serialized)
struct StockReadPathTests {
    private func entry(_ id: String) -> CatalogStockEntry {
        CatalogStockEntry(id: id, title: id, creator: nil, subjects: ["fiction"], downloads: 1, licenseurl: nil, year: nil)
    }

    private func undecodable(_ surface: String, in store: CatalogStockStore) {
        FileManager.default.createFile(atPath: store.file(surface: surface).path, contents: Data("not a stock".utf8))
    }

    /// A store of the app's kind over a folder of its own.
    private struct Own {
        let folder: OwnFolder
        let settings = OwnDefaults()
        let store: CatalogStockStore

        init() throws {
            folder = try OwnFolder()
            store = CatalogStockStore(folder: folder.url)
        }

        func ids(_ surface: String) -> [String]? { store.load(surface: surface)?.entries.map(\.id) }

        func remove() {
            folder.remove()
            settings.remove()
        }
    }

    @Test("a read of a stock file with ids twice writes nothing and hands back the healed form")
    func aReadWritesNothing() throws {
        let surface = "heal"
        let own = try Own()
        defer { own.remove() }
        #expect(own.store.save(CatalogStock(surface: surface, takenAt: 1, entries: [entry("a"), entry("a"), entry("b")])))
        let path = own.store.file(surface: surface).path
        let before = FileManager.default.contents(atPath: path)
        let reading = own.store.loadDiagnosed(surface: surface)
        #expect(FileManager.default.contents(atPath: path) == before, "the read wrote the file")
        #expect(reading.healed?.entries.map(\.id) == ["a", "b"], "the read did not hand back the healed form")
    }

    @Test("a read of a stock file that does not decode leaves it where it is and says to set it aside")
    func aReadMovesNothing() throws {
        let surface = "aside"
        let own = try Own()
        defer { own.remove() }
        undecodable(surface, in: own.store)
        let url = own.store.file(surface: surface)
        let reading = own.store.loadDiagnosed(surface: surface)
        #expect(FileManager.default.fileExists(atPath: url.path), "the read moved the file")
        #expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("corrupt").path), "the read set the file aside")
        #expect(reading.setAside, "the read did not say to set the file aside")
    }

    /// A load that read the file, held, and goes on after `persist` wrote
    /// the fresh stock.
    private func raced(_ surface: String, _ own: Own) async throws -> Bool {
        let gate = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        let read = OSAllocatedUnfairLock(initialState: false)
        let store = own.store
        let service = CatalogStockService(fetch: CatalogStockRetryTests.FailingFetch(), store: store, onWiFi: { true },
                                          retryDefaults: own.settings.defaults,
                                          decode: { name in
                                              let reading = store.loadDiagnosed(
                                                  surface: name, afterRead: {
                                                      read.withLock { $0 = true }
                                                      _ = gate.wait(timeout: .now() + 10)
                                                  })
                                              done.signal()
                                              return reading
                                          })
        _ = service.read(surface)
        // Asked before the write: afterwards the question begins a load of its own.
        let held = Task { await service.awaitStock(surface) }
        // The load starts on the main actor's next turn and reads off it:
        // the write comes only once the old file is read.
        try #require(await eventually("the load read the old file") { read.withLock { $0 } })
        let written = service.persist(CatalogStock(surface: surface, takenAt: 2, entries: [entry("new")]))
        gate.signal()
        Self.ended(done)
        _ = await held.value
        return written
    }

    /// Waits until the held load ended its read.
    private nonisolated static func ended(_ done: DispatchSemaphore) {
        _ = done.wait(timeout: .now() + 10)
    }

    @Test("a load that heals and ends after a write leaves the fresh stock on the disk")
    func aHealAfterAWriteLeavesTheFreshStock() async throws {
        let surface = "race-heal"
        let own = try Own()
        defer { own.remove() }
        #expect(own.store.save(CatalogStock(surface: surface, takenAt: 1, entries: [entry("old"), entry("old")])))
        #expect(try await raced(surface, own), "the precondition: the fresh stock was written")
        #expect(own.ids(surface) == ["new"], "the read wrote the old stock over the fresh one: \(String(describing: own.ids(surface)))")
    }

    @Test("a load that finds the file undecodable and ends after a write leaves the fresh stock where it is")
    func anAsideAfterAWriteLeavesTheFreshStock() async throws {
        let surface = "race-aside"
        let own = try Own()
        defer { own.remove() }
        undecodable(surface, in: own.store)
        #expect(try await raced(surface, own), "the precondition: the fresh stock was written")
        #expect(own.ids(surface) == ["new"], "the read set the fresh stock aside: \(String(describing: own.ids(surface)))")
    }

    @Test("with no write in between, a load heals the file and sets an undecodable one aside, as before")
    func withoutAWriteTheLoadStillHealsAndSetsAside() async throws {
        let own = try Own()
        defer { own.remove() }
        let service = CatalogStockService(fetch: CatalogStockRetryTests.FailingFetch(), store: own.store, onWiFi: { true },
                                          retryDefaults: own.settings.defaults)
        let healing = "quiet-heal"
        #expect(own.store.save(CatalogStock(surface: healing, takenAt: 1, entries: [entry("a"), entry("a")])))
        _ = await service.awaitStock(healing)
        _ = service.read(healing)
        _ = await service.awaitStock(healing)
        let raw = try #require(FileManager.default.contents(atPath: own.store.file(surface: healing).path))
        let onDisk = try JSONDecoder().decode(CatalogStock.self, from: raw)
        #expect(onDisk.entries.count == 1, "the doubled id was not healed on the disk")
        let broken = "quiet-aside"
        undecodable(broken, in: own.store)
        _ = service.read(broken)
        _ = await service.awaitStock(broken)
        let url = own.store.file(surface: broken)
        #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("corrupt").path), "the undecodable file was not set aside")
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}
#endif
