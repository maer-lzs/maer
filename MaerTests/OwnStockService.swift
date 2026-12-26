// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
@testable import Maer

/// The network of a catalogue stock service, answered by the test: each
/// question is written down in the order it came, and its closure answers.
/// A question nobody answers fails as an unreachable host.
nonisolated final class StockWire: CatalogStockFetching {
    typealias Slice = CatalogStockFetch.Slice

    struct Answers: Sendable {
        /// The size the question about cellular names; nil names none.
        var megabytes: Int?
        var slice: @Sendable (_ query: String, _ cursor: String?) async throws -> Slice = { _, _ in throw URLError(.cannotConnectToHost) }
        var since: @Sendable (_ query: String, _ watermark: String) async throws -> Slice = { _, _ in throw URLError(.cannotConnectToHost) }
        /// Handed the question the news asks before its next slice.
        var toldBySince: @Sendable (_ mayGoOn: @Sendable () async -> Bool) async -> Void = { _ in }
        var dump: @Sendable (_ partial: CatalogStockFetch.DumpPartial) async throws -> [CatalogStockEntry] = { _ in throw URLError(.cannotConnectToHost) }
        var popularity: @Sendable (_ page: Int) async throws -> (counts: [String: Int], hasMore: Bool) = { _ in throw URLError(.cannotConnectToHost) }
    }

    private let answers: Answers
    private let asked = Mutex<[String]>([])

    init(_ answers: Answers = Answers()) { self.answers = answers }

    /// `slice <query> <cursor>`, `since <query> <watermark>`, `dump <surface>`,
    /// `popularity <page>`.
    var questions: [String] { asked.withLock { $0 } }

    private func note(_ question: String) { asked.withLock { $0.append(question) } }

    func transferMegabytes(surface: String) -> Int? { answers.megabytes }
    func archiveSlice(query: String, cursor: String?) async throws -> Slice {
        note("slice \(query) \(cursor ?? "-")")
        return try await answers.slice(query, cursor)
    }
    func archiveSince(query: String, watermark: String, mayGoOn: @escaping @Sendable () async -> Bool) async throws -> Slice {
        note("since \(query) \(watermark)")
        let answer = try await answers.since(query, watermark)
        await answers.toldBySince(mayGoOn)
        return answer
    }
    func gutenbergStock(partial: CatalogStockFetch.DumpPartial) async throws -> [CatalogStockEntry] {
        note("dump \(partial.name)")
        return try await answers.dump(partial)
    }
    func gutenbergPopularityPage(_ page: Int) async throws -> (counts: [String: Int], hasMore: Bool) {
        note("popularity \(page)")
        return try await answers.popularity(page)
    }
}

/// A catalogue stock service of a test's own: its folder, its record of the
/// gap, its clock, its network, never the app's:
///
///     let own = try OwnStockService()
///     defer { own.remove() }
@MainActor
struct OwnStockService {
    let folder: OwnFolder
    let settings: OwnDefaults
    let clock: HandClock
    let wire: StockWire
    let store: CatalogStockStore
    let service: CatalogStockService

    init(_ answers: StockWire.Answers = .init(), clock: HandClock = HandClock(), onWiFi: Bool = true, onHotspot: Bool = false) throws {
        let folder = try OwnFolder()
        let settings = OwnDefaults()
        let wire = StockWire(answers)
        let store = CatalogStockStore(folder: folder.url)
        self.folder = folder
        self.settings = settings
        self.clock = clock
        self.wire = wire
        self.store = store
        service = CatalogStockService(fetch: wire, store: store, onWiFi: { onWiFi }, onHotspot: { onHotspot },
                                      retryDefaults: settings.defaults, now: clock.date)
    }

    func remove() {
        folder.remove()
        settings.remove()
    }

    nonisolated static func entry(_ id: String, downloads: Int? = 1, music: Bool? = nil) -> CatalogStockEntry {
        CatalogStockEntry(id: id, title: id, creator: nil, subjects: ["fiction"], downloads: downloads,
                          licenseurl: nil, year: nil, music: music)
    }

    nonisolated static func stock(_ surface: String, _ ids: [String], takenAt: Double = 1, watermark: String? = nil,
                                  cursor: String? = nil, music: Bool? = nil) -> CatalogStock {
        CatalogStock(surface: surface, takenAt: takenAt, watermark: watermark,
                     entries: ids.map { entry($0, music: music) }, fetchCursor: cursor)
    }
}
#endif
