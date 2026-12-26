// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// A failed update of a catalogue stock waits before it asks again: 15 min,
/// then 1 h, then 6 h, the same steps as the service's own fetch. The gap
/// holds with and without a kept stock and outlasts a restart; a success
/// ends it.
struct CatalogStockRetryTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("the gap after one, two, three and more failures in a row: 15 min, 1 h, then 6 h")
    func theStepsAreTheServices() {
        #expect(CatalogStockRetry.gap(afterFailures: 0) == 0)
        #expect(CatalogStockRetry.gap(afterFailures: 1) == 900)
        #expect(CatalogStockRetry.gap(afterFailures: 2) == 3_600)
        #expect(CatalogStockRetry.gap(afterFailures: 3) == 21_600)
        #expect(CatalogStockRetry.gap(afterFailures: 7) == 21_600, "the last step holds")
    }

    @Test("inside the gap no occasion asks, after it one does; a success ends the gap")
    func theGapHoldsAndASuccessEndsIt() {
        let once = CatalogStockRetry.none.failed(at: start)
        #expect(!once.mayAsk(now: start.addingTimeInterval(899)))
        #expect(once.wait(now: start.addingTimeInterval(600)) == 300)
        #expect(once.mayAsk(now: start.addingTimeInterval(900)))
        let twice = once.failed(at: start.addingTimeInterval(900))
        #expect(!twice.mayAsk(now: start.addingTimeInterval(900 + 3_599)))
        #expect(twice.mayAsk(now: start.addingTimeInterval(900 + 3_600)))
        #expect(CatalogStockRetry.none.mayAsk(now: start), "a success leaves no gap")
    }

    /// The clock set back: the last failure lies after now. The kept entry
    /// outlasts the restart, so a wait without a ceiling would hold the
    /// surface for as long as the clock was set back.
    @Test("a failure after now counts as now: the wait never exceeds its step")
    func aFailureInTheFutureCountsAsNow() {
        let anHourAhead = CatalogStockRetry.none.failed(at: start.addingTimeInterval(3_600))
        #expect(anHourAhead.wait(now: start) == 900)
        let aYearAhead = CatalogStockRetry(failures: 3, lastFailure: start.addingTimeInterval(365 * 86_400))
        #expect(aYearAhead.wait(now: start) == 21_600)
        let once = CatalogStockRetry.none.failed(at: start)
        #expect(once.wait(now: start.addingTimeInterval(100)) == 800)
        #expect(once.wait(now: start.addingTimeInterval(1_000)) == 0)
        #expect(CatalogStockRetry.none.wait(now: start) == 0)
    }

    /// Before the gap outlasted a restart, a restart ran, and its failure
    /// showed: a kept stock its count, none the sentence. The gap shows the
    /// same.
    @Test("a surface shows after a failure and in the gap what it holds, or the sentence")
    func theGapShowsWhatAFailureShows() {
        #expect(CatalogStockService.shownAfterFailure(keptCount: nil) == .failed)
        #expect(CatalogStockService.shownAfterFailure(keptCount: 3) == .ready(3))
    }

    @Test("the gap outlasts a restart: written, read again, the same; an unreadable entry is no failure")
    func theGapOutlastsARestart() throws {
        let suite = "CatalogStockRetryTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let kept = CatalogStockRetry.none.failed(at: start).failed(at: start.addingTimeInterval(900))
        kept.store(surface: "librivox", defaults: defaults)
        #expect(CatalogStockRetry.load(surface: "librivox", defaults: defaults) == kept)
        #expect(CatalogStockRetry.load(surface: "netlabels", defaults: defaults) == .none)
        defaults.set("not a record", forKey: CatalogStockRetry.key(surface: "oldtimeradio"))
        #expect(CatalogStockRetry.load(surface: "oldtimeradio", defaults: defaults) == .none)
        CatalogStockRetry.none.store(surface: "librivox", defaults: defaults)
        #expect(defaults.object(forKey: CatalogStockRetry.key(surface: "librivox")) == nil, "a success leaves no entry")
    }

    // MARK: - Driven over the seam

    /// A network that fails every fetch and counts them.
    final class FailingFetch: CatalogStockFetching {
        private let count = Mutex(0)
        var calls: Int { count.withLock { $0 } }
        private func fail() throws -> Never {
            count.withLock { $0 += 1 }
            throw URLError(.cannotConnectToHost)
        }
        func transferMegabytes(surface: String) -> Int? { nil }
        func archiveSlice(query: String, cursor: String?) async throws -> CatalogStockFetch.Slice { try fail() }
        func archiveSince(query: String, watermark: String, mayGoOn: @escaping @Sendable () async -> Bool) async throws -> CatalogStockFetch.Slice { try fail() }
        func gutenbergStock(partial: CatalogStockFetch.DumpPartial) async throws -> [CatalogStockEntry] { try fail() }
        func gutenbergPopularityPage(_ page: Int) async throws -> (counts: [String: Int], hasMore: Bool) { try fail() }
    }

    private static let surface = "seam"
    private static let query = "collection:test"

    /// A service over the network `answers` gives, by default one that
    /// fails every question; with a kept stock of one entry on wish.
    @MainActor
    private func driven(keptStock: Bool, _ answers: StockWire.Answers = .init(),
                        _ body: (OwnStockService) async throws -> Void) async throws {
        let own = try OwnStockService(answers)
        defer { own.remove() }
        if keptStock { try #require(own.store.save(OwnStockService.stock(Self.surface, ["a"]))) }
        try await body(own)
    }

    @MainActor
    private func retry(_ own: OwnStockService) -> CatalogStockRetry {
        CatalogStockRetry.load(surface: Self.surface, defaults: own.settings.defaults)
    }

    @Test("the line of a failed update names the count and the next try, with and without a kept stock", arguments: [true, false]) @MainActor
    func aFailureWithAKeptStockIsNoted(keptStock: Bool) async throws {
        try await driven(keptStock: keptStock) { own in
            // A name of its own: the log holds the lines of every service.
            let surface = "line-\(UUID().uuidString)"
            if keptStock { try #require(own.store.save(OwnStockService.stock(surface, ["a"]))) }
            let since = Date()
            await own.service.ensureStock(surface: surface, archiveQuery: Self.query)
            own.clock.advance(900)
            await own.service.ensureStock(surface: surface, archiveQuery: Self.query)
            let lines = try AppLogLines.library(since: since, prefix: "STOCK \(surface) failed: ")
            try #require(lines.count == 2, "\(lines)")
            #expect(lines[0].hasSuffix("failures=1 next=900 s"))
            #expect(lines[1].hasSuffix("failures=2 next=3600 s"))
        }
    }

    @Test("the gap grows with each failure in a row and the record of the surface is its only source") @MainActor
    func theGapHasOneSource() async throws {
        try await driven(keptStock: true) { own in
            func occasion() async -> Int {
                await own.service.ensureStock(surface: Self.surface, archiveQuery: Self.query)
                return own.wire.questions.count
            }
            #expect(await occasion() == 1)
            for (asked, gap) in [(1, 900.0), (2, 3_600), (3, 21_600), (4, 21_600)] {
                own.clock.advance(gap - 1)
                #expect(await occasion() == asked, "asked inside the gap of \(gap) s")
                own.clock.advance(1)
                #expect(await occasion() == asked + 1, "the gap of \(gap) s outlasted its end")
            }
            // A second record beside this one would go on holding.
            CatalogStockRetry.none.store(surface: Self.surface, defaults: own.settings.defaults)
            #expect(await occasion() == 6, "the surface waits past its record")
        }
    }

    @Test("a cancelled run is no failure: nothing is noted, the surface goes back to rest, the next occasion asks",
          arguments: [true, false]) @MainActor
    func aCancellationIsNoFailure(keptStock: Bool) async throws {
        var answers = StockWire.Answers()
        answers.slice = { _, _ in throw CancellationError() }
        try await driven(keptStock: keptStock, answers) { own in
            await own.service.ensureStock(surface: Self.surface, archiveQuery: Self.query)
            #expect(own.wire.questions.count == 1, "the precondition: the run was under way")
            #expect(retry(own) == .none, "a cancelled run was noted as a failure")
            #expect(own.service.state(Self.surface) == .idle, "a cancelled run shows \(own.service.state(Self.surface))")
            await own.service.ensureStock(surface: Self.surface, archiveQuery: Self.query)
            #expect(own.wire.questions.count == 2, "a cancelled run began a gap")
        }
    }

    @Test("with a kept stock a failed update shows the stock, notes the gap, and an occasion in the gap fetches nothing") @MainActor
    func aKeptStockInTheGap() async throws {
        try await driven(keptStock: true) { own in
            await own.service.ensureStock(surface: Self.surface, archiveQuery: Self.query)
            #expect(own.wire.questions.count == 1, "the precondition: the update was asked")
            #expect(retry(own).failures == 1, "the failure with a kept stock is not noted")
            #expect(own.service.state(Self.surface) == .ready(1), "a failed update hides the kept stock")
            await own.service.ensureStock(surface: Self.surface, archiveQuery: Self.query)
            #expect(own.wire.questions.count == 1, "an occasion in the gap fetched")
            #expect(own.service.state(Self.surface) == .ready(1), "the gap leaves the surface without the kept stock")
        }
    }

    @Test("without a stock a failed first fetch says it, and an occasion in the gap fetches nothing, also after a restart") @MainActor
    func noStockInTheGap() async throws {
        try await driven(keptStock: false) { own in
            await own.service.ensureStock(surface: Self.surface, archiveQuery: Self.query)
            #expect(own.service.state(Self.surface) == .failed)
            await own.service.ensureStock(surface: Self.surface, archiveQuery: Self.query)
            #expect(own.wire.questions.count == 1, "an occasion in the gap fetched")
            #expect(own.service.state(Self.surface) == .failed, "the gap leaves the surface without the sentence")
            let restarted = CatalogStockService(fetch: own.wire, store: own.store, onWiFi: { true },
                                                retryDefaults: own.settings.reopened, now: own.clock.date)
            await restarted.ensureStock(surface: Self.surface, archiveQuery: Self.query)
            #expect(own.wire.questions.count == 1, "a restart ended the gap")
            #expect(restarted.state(Self.surface) == .failed)
        }
    }

    @Test("after the gap the next occasion asks once, and a success ends the row of failures") @MainActor
    func afterTheGapItAsksOnce() async throws {
        let calls = Mutex(0)
        var answers = StockWire.Answers()
        answers.slice = { _, _ in
            guard calls.withLock({ $0 += 1; return $0 }) > 1 else { throw URLError(.cannotConnectToHost) }
            return .init(entries: [OwnStockService.entry("b")], cursor: nil, total: 1)
        }
        try await driven(keptStock: true, answers) { own in
            await own.service.ensureStock(surface: Self.surface, archiveQuery: Self.query)
            #expect(retry(own).failures == 1)
            own.clock.advance(CatalogStockRetry.gap(afterFailures: 1) + 1)
            await own.service.ensureStock(surface: Self.surface, archiveQuery: Self.query)
            #expect(own.wire.questions.count == 2, "after the gap: \(own.wire.questions)")
            #expect(retry(own) == .none, "a success left the gap standing")
            #expect(own.service.state(Self.surface) == .ready(1))
        }
    }
}
#endif
