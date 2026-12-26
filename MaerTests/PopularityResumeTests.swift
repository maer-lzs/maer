// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// Gutenberg's popularity is gathered page by page after the dump. It ran
/// only right after a fresh dump finished: a gathering that stopped (no
/// Wi-Fi, an error) was never taken up again while the kept stock was
/// fresh, though its comment said the next run continues.
struct PopularityResumeTests {
    @Test("a kept Gutenberg stock without its whole ranking resumes the gathering; nothing else does")
    func theTable() {
        #expect(CatalogStockService.resumesPopularity(surface: CatalogSource.gutenberg.rawValue, complete: false))
        #expect(!CatalogStockService.resumesPopularity(surface: CatalogSource.gutenberg.rawValue, complete: true))
        #expect(!CatalogStockService.resumesPopularity(surface: CatalogSource.archiveBooks.rawValue, complete: false))
    }

    nonisolated private static let surface = CatalogSource.gutenberg.rawValue

    /// A shelf and one of the subjects it is cut along.
    nonisolated private static func shelf() throws -> (key: String, term: String) {
        let key = try #require(CatalogGenreAxis.librivoxShelves.first?.key)
        return (key, try #require(CatalogGenreAxis.subjects(forShelf: key).first))
    }

    nonisolated private static func work(_ id: String, _ term: String) -> CatalogStockEntry {
        CatalogStockEntry(id: id, title: id, creator: nil, subjects: [term], downloads: nil, licenseurl: nil, year: nil, music: false)
    }

    /// A service whose kept stock with its whole ranking is 31 days old. The
    /// new dump adds a work, and `popularity` answers for the ranking.
    @MainActor
    private static func aged(_ popularity: @escaping @Sendable (Int) async throws -> (counts: [String: Int], hasMore: Bool)) throws -> OwnStockService {
        let term = try shelf().term
        var answers = StockWire.Answers()
        answers.dump = { _ in [work("gut:1", term), work("gut:2", term)] }
        answers.popularity = popularity
        let own = try OwnStockService(answers)
        var held = CatalogStock(surface: surface, takenAt: Date().timeIntervalSince1970 - 31 * 86_400, watermark: nil,
                                entries: [work("gut:1", term)])
        held.popularity = ["gut:1": 5]
        held.popularityPage = 3
        held.popularityComplete = true
        #expect(own.store.save(held))
        return own
    }

    @Test("after a new dump the ranking is gathered again from its first page, and the works that came get their count")
    @MainActor func aNewDumpGathersTheRankingAgain() async throws {
        let own = try Self.aged { page in
            page == 1 ? (counts: ["gut:2": 90], hasMore: true) : (counts: ["gut:1": 6], hasMore: false)
        }
        defer { own.remove() }
        await own.service.ensureStock(surface: Self.surface, archiveQuery: nil)
        await eventually("the whole ranking is written") {
            own.store.load(surface: Self.surface)?.popularity == ["gut:1": 6, "gut:2": 90]
        }
        #expect(own.wire.questions.filter { $0.hasPrefix("popularity") } == ["popularity 1", "popularity 2"])
        // Whole now: the next occasion gathers nothing.
        await own.service.ensureStock(surface: Self.surface, archiveQuery: nil)
        await own.service.gatherGutenbergPopularity()
        #expect(own.wire.questions.count == 3, "a whole ranking was gathered once more: \(own.wire.questions)")
    }

    @Test("until the new ranking is whole the old one orders the shelves, and a gathering that stopped goes on at its page")
    @MainActor func theOldRankingStandsMeanwhile() async throws {
        let failing = Mutex(true)
        let own = try Self.aged { page in
            if page == 1 { return (counts: ["gut:2": 90], hasMore: true) }
            if failing.withLock({ $0 }) { throw URLError(.timedOut) }
            return (counts: ["gut:1": 6], hasMore: false)
        }
        defer { own.remove() }
        await own.service.ensureStock(surface: Self.surface, archiveQuery: nil)
        await eventually("the gathering stopped at its second page") { own.wire.questions.last == "popularity 2" }
        let stock = try #require(own.store.load(surface: Self.surface))
        #expect(stock.entries.map(\.id) == ["gut:1", "gut:2"], "the precondition: the new dump stands")
        #expect(stock.popularity?["gut:1"] == 5, "an old count went before its new one came")
        #expect(CatalogShelfSource.localShelf(surface: Self.surface, shelf: try Self.shelf().key, rows: 12, stock: stock) != nil,
                "the shelves ask the network until the ranking is whole again")
        failing.withLock { $0 = false }
        await own.service.ensureStock(surface: Self.surface, archiveQuery: nil)
        await eventually("the ranking is whole") { own.store.load(surface: Self.surface)?.popularity?["gut:1"] == 6 }
        #expect(own.wire.questions.filter { $0.hasPrefix("popularity") } == ["popularity 1", "popularity 2", "popularity 2"])
    }

    /// The new dump lands while the last page of the old ranking is on the
    /// wire. `renews`: the ranking was whole once and is being renewed.
    @Test("a new dump that lands while a page is asked sends the gathering back to the first page, and the ranking is whole only with it",
          arguments: [false, true])
    @MainActor func aDumpThatLandsMeanwhileBeginsAgain(renews: Bool) async throws {
        let term = try Self.shelf().term
        let landing = Mutex<(@MainActor @Sendable () -> Void)?>(nil)
        var answers = StockWire.Answers()
        answers.popularity = { page in
            if page == 1 { return (counts: ["gut:2": 90], hasMore: true) }
            let land = landing.withLock { waiting in
                defer { waiting = nil }
                return waiting
            }
            if let land { await land() }
            return (counts: ["gut:1": 6], hasMore: false)
        }
        let own = try OwnStockService(answers)
        defer { own.remove() }
        var held = CatalogStock(surface: Self.surface, takenAt: 1, watermark: nil, entries: [Self.work("gut:1", term)])
        held.popularity = ["gut:1": 5]
        held.popularityPage = 2
        if renews {
            held.popularityComplete = true
            held.popularityRenewing = true
        }
        try #require(own.store.save(held))
        var dump = held
        dump.entries = [Self.work("gut:1", term), Self.work("gut:2", term)]
        dump.takenAt = 2
        let service = own.service, fresh = CatalogStockRules.renewingPopularity(dump)
        landing.withLock { $0 = { _ = service.persist(fresh) } }
        await service.gatherGutenbergPopularity()
        let stock = try #require(own.store.load(surface: Self.surface))
        #expect(stock.entries.map(\.id) == ["gut:1", "gut:2"], "the precondition: the new dump stands")
        #expect(own.wire.questions == ["popularity 2", "popularity 1", "popularity 2"])
        #expect(stock.popularity == ["gut:1": 6, "gut:2": 90], "a new work has no count although the ranking counts as whole")
        #expect(CatalogStockRules.popularityIsWhole(stock))
    }

    @Test("a stock written before the ranking was renewed still reads")
    func theOldFormReads() throws {
        let old = #"{"surface":"gutenberg","takenAt":1,"entries":[],"popularity":{"gut:1":5},"popularityPage":3,"popularityComplete":true}"#
        let stock = try JSONDecoder().decode(CatalogStock.self, from: Data(old.utf8))
        #expect(stock.popularity == ["gut:1": 5] && stock.popularityComplete == true)
    }
}
#endif
