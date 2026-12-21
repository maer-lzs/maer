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

    private func clean(_ surface: String) {
        let url = CatalogStockStore.fileURL(surface: surface)
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: url.appendingPathExtension("corrupt"))
    }

    private func undecodable(_ surface: String) {
        FileManager.default.createFile(atPath: CatalogStockStore.fileURL(surface: surface).path,
                                       contents: Data("not a stock".utf8))
    }

    private func ids(_ surface: String) -> [String]? {
        CatalogStockStore.shared.load(surface: surface)?.entries.map(\.id)
    }

    private func defaults() throws -> (UserDefaults, String) {
        let suite = "StockReadPathTests-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: suite)), suite)
    }

    @Test("a read of a stock file with ids twice writes nothing and hands back the healed form")
    func aReadWritesNothing() throws {
        let surface = "readpath-heal-\(UUID().uuidString)"
        defer { clean(surface) }
        #expect(CatalogStockStore.shared.save(CatalogStock(surface: surface, takenAt: 1, entries: [entry("a"), entry("a"), entry("b")])))
        let path = CatalogStockStore.fileURL(surface: surface).path
        let before = FileManager.default.contents(atPath: path)
        let reading = CatalogStockStore.shared.loadDiagnosed(surface: surface)
        #expect(FileManager.default.contents(atPath: path) == before, "the read wrote the file")
        #expect(reading.healed?.entries.map(\.id) == ["a", "b"], "the read did not hand back the healed form")
    }

    @Test("a read of a stock file that does not decode leaves it where it is and says to set it aside")
    func aReadMovesNothing() {
        let surface = "readpath-aside-\(UUID().uuidString)"
        defer { clean(surface) }
        undecodable(surface)
        let url = CatalogStockStore.fileURL(surface: surface)
        let reading = CatalogStockStore.shared.loadDiagnosed(surface: surface)
        #expect(FileManager.default.fileExists(atPath: url.path), "the read moved the file")
        #expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("corrupt").path), "the read set the file aside")
        #expect(reading.setAside, "the read did not say to set the file aside")
    }

    /// A load that read the file, held, and goes on after `persist` wrote
    /// the fresh stock.
    private func raced(_ surface: String, defaults: UserDefaults) async throws -> Bool {
        let gate = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        let read = OSAllocatedUnfairLock(initialState: false)
        let service = CatalogStockService(fetch: CatalogStockRetryTests.FailingFetch(), onWiFi: { true }, retryDefaults: defaults,
                                          decode: { name in
                                              let reading = CatalogStockStore.shared.loadDiagnosed(
                                                  surface: name, afterRead: {
                                                      read.withLock { $0 = true }
                                                      _ = gate.wait(timeout: .now() + 2)
                                                  })
                                              done.signal()
                                              return reading
                                          })
        _ = service.read(surface)
        // The load starts on the main actor's next turn and reads off it:
        // the write comes only once the old file is read.
        for _ in 0..<10_000 where !read.withLock({ $0 }) { await Task.yield() }
        try #require(read.withLock { $0 }, "the precondition: the load read the old file")
        let written = service.persist(CatalogStock(surface: surface, takenAt: 2, entries: [entry("new")]))
        gate.signal()
        Self.ended(done)
        _ = await service.awaitStock(surface)
        return written
    }

    /// Waits, at most three seconds, until the held load ended its read.
    private nonisolated static func ended(_ done: DispatchSemaphore) {
        _ = done.wait(timeout: .now() + 3)
    }

    @Test("a load that heals and ends after a write leaves the fresh stock on the disk")
    func aHealAfterAWriteLeavesTheFreshStock() async throws {
        let surface = "readpath-race-heal-\(UUID().uuidString)"
        defer { clean(surface) }
        let (defaults, suite) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(CatalogStockStore.shared.save(CatalogStock(surface: surface, takenAt: 1, entries: [entry("old"), entry("old")])))
        #expect(try await raced(surface, defaults: defaults), "the precondition: the fresh stock was written")
        #expect(ids(surface) == ["new"], "the read wrote the old stock over the fresh one: \(String(describing: ids(surface)))")
    }

    @Test("a load that finds the file undecodable and ends after a write leaves the fresh stock where it is")
    func anAsideAfterAWriteLeavesTheFreshStock() async throws {
        let surface = "readpath-race-aside-\(UUID().uuidString)"
        defer { clean(surface) }
        let (defaults, suite) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        undecodable(surface)
        #expect(try await raced(surface, defaults: defaults), "the precondition: the fresh stock was written")
        #expect(ids(surface) == ["new"], "the read set the fresh stock aside: \(String(describing: ids(surface)))")
    }

    @Test("with no write in between, a load heals the file and sets an undecodable one aside, as before")
    func withoutAWriteTheLoadStillHealsAndSetsAside() async throws {
        let (defaults, suite) = try defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = CatalogStockService(fetch: CatalogStockRetryTests.FailingFetch(), onWiFi: { true }, retryDefaults: defaults)
        let healing = "readpath-quiet-heal-\(UUID().uuidString)"
        defer { clean(healing) }
        #expect(CatalogStockStore.shared.save(CatalogStock(surface: healing, takenAt: 1, entries: [entry("a"), entry("a")])))
        _ = await service.awaitStock(healing)
        _ = service.read(healing)
        _ = await service.awaitStock(healing)
        let raw = try #require(FileManager.default.contents(atPath: CatalogStockStore.fileURL(surface: healing).path))
        let onDisk = try JSONDecoder().decode(CatalogStock.self, from: raw)
        #expect(onDisk.entries.count == 1, "the doubled id was not healed on the disk")
        let broken = "readpath-quiet-aside-\(UUID().uuidString)"
        defer { clean(broken) }
        undecodable(broken)
        _ = service.read(broken)
        _ = await service.awaitStock(broken)
        let url = CatalogStockStore.fileURL(surface: broken)
        #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("corrupt").path), "the undecodable file was not set aside")
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}
#endif
