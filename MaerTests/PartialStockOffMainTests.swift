// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import os
import Synchronization
import Testing
@testable import Maer

/// A stock run keeps what it reached after every slice. The service is on
/// the main actor, and it read and wrote the whole stock (tens of thousands
/// of entries) there for each slice: a hang per slice while a page scrolled.
/// The partial keep runs off the main actor, one slice after the other.
@MainActor
struct PartialStockOffMainTests {
    /// An archive that answers one slice and then fails; before it fails it
    /// looks what the first slice left on the disk.
    private final class TwoSlices: CatalogStockFetching {
        private let store: CatalogStockStore
        private let surface: String
        let kept = Mutex<[CatalogStock?]>([])

        init(store: CatalogStockStore, surface: String) {
            self.store = store
            self.surface = surface
        }

        func transferMegabytes(surface: String) -> Int? { nil }
        func archiveSlice(query: String, cursor: String?) async throws -> CatalogStockFetch.Slice {
            guard cursor != nil else {
                let entry = CatalogStockEntry(id: "a", title: "a", creator: nil, subjects: ["fiction"], downloads: 1, licenseurl: nil, year: nil)
                return CatalogStockFetch.Slice(entries: [entry], cursor: "next", total: 2)
            }
            kept.withLock { $0.append(store.load(surface: surface)) }
            throw URLError(.networkConnectionLost)
        }
        func archiveSince(query: String, watermark: String, mayGoOn: @escaping @Sendable () async -> Bool) async throws -> CatalogStockFetch.Slice { throw URLError(.badURL) }
        func gutenbergStock(partial: CatalogStockFetch.DumpPartial) async throws -> [CatalogStockEntry] { throw URLError(.badURL) }
        func gutenbergPopularityPage(_ page: Int) async throws -> (counts: [String: Int], hasMore: Bool) { throw URLError(.badURL) }
    }

    @Test("a slice stands on the disk before the next one is asked, and every read of the stock file runs off the main thread")
    func thePartialKeepIsOffMain() async throws {
        let folder = try OwnFolder()
        let own = OwnDefaults()
        defer { folder.remove(); own.remove() }
        let store = CatalogStockStore(folder: folder.url)
        let fetch = TwoSlices(store: store, surface: "paged")
        let threads = OSAllocatedUnfairLock(initialState: [Bool]())
        let service = CatalogStockService(fetch: fetch, store: store, onWiFi: { true }, retryDefaults: own.defaults,
                                          decode: { surface in
                                              threads.withLock { $0.append(Thread.isMainThread) }
                                              return store.loadDiagnosed(surface: surface)
                                          })
        await service.ensureStock(surface: "paged", archiveQuery: "collection:paged")
        let kept = fetch.kept.withLock { $0 }
        #expect(kept.count == 1, "the precondition: the second slice was asked once")
        #expect(kept.first??.entries.map(\.id) == ["a"], "the next slice was asked before the first one was written down")
        #expect(kept.first??.fetchCursor == "next", "the partial stock does not say where to go on")
        // The run reads at its start, before the partial is written, and after its failure.
        let onMain = threads.withLock { $0 }
        #expect(onMain.count >= 3 && !onMain.contains(true), "reads on the main thread: \(onMain)")
    }
}
#endif
