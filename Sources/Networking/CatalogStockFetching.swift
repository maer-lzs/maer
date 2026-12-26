// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What the stock service asks of the network, handed in so a witness can
/// answer it: the five fetches of `CatalogStockFetch`. The app passes
/// `LiveCatalogStockFetch`, which forwards each of them unchanged.
protocol CatalogStockFetching: Sendable {
    func transferMegabytes(surface: String) -> Int?
    func archiveSlice(query: String, cursor: String?) async throws -> CatalogStockFetch.Slice
    /// `mayGoOn` is asked before every slice after the first.
    func archiveSince(query: String, watermark: String, mayGoOn: @escaping @Sendable () async -> Bool) async throws -> CatalogStockFetch.Slice
    func gutenbergStock(partial: CatalogStockFetch.DumpPartial) async throws -> [CatalogStockEntry]
    func gutenbergPopularityPage(_ page: Int) async throws -> (counts: [String: Int], hasMore: Bool)
}

/// The fetches as the app makes them.
struct LiveCatalogStockFetch: CatalogStockFetching {
    func transferMegabytes(surface: String) -> Int? { CatalogStockFetch.transferMegabytes(surface: surface) }
    func archiveSlice(query: String, cursor: String?) async throws -> CatalogStockFetch.Slice {
        try await CatalogStockFetch.archiveSlice(query: query, cursor: cursor)
    }
    func archiveSince(query: String, watermark: String, mayGoOn: @escaping @Sendable () async -> Bool) async throws -> CatalogStockFetch.Slice {
        try await CatalogStockFetch.archiveSince(query: query, watermark: watermark, mayGoOn: mayGoOn)
    }
    func gutenbergStock(partial: CatalogStockFetch.DumpPartial) async throws -> [CatalogStockEntry] {
        try await CatalogStockFetch.gutenbergStock(partial: partial)
    }
    func gutenbergPopularityPage(_ page: Int) async throws -> (counts: [String: Int], hasMore: Bool) {
        try await CatalogStockFetch.gutenbergPopularityPage(page)
    }
}
