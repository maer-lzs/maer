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

    private func service() throws -> String {
        let file = try #require(ProjectFileIntegrityTests.sourceFiles().first { $0.lastPathComponent == "CatalogStockService.swift" })
        return try SourceTree.text(file)
    }

    private func body(of start: String, in text: String, length: Int = 4_000) throws -> Substring {
        let at = try #require(text.range(of: start), "no \(start)")
        return text[at.lowerBound...].prefix(length)
    }

    /// The case that asked without a gap: a kept stock. The branch for it
    /// returns early, so the failure must be noted before it.
    @Test("the line of a failed update names the count and the next try", .needsTheSources)
    func aFailureWithAKeptStockIsNoted() throws {
        let text = try service()
        let report = try body(of: "    private func report(_ error: Error, surface: String) async {", in: text, length: 2_400)
        // That the failure is noted, also with a kept stock, the witnesses
        // over the seam below drive; a log line is read here.
        #expect(report.contains("failures=") && report.contains("next="), "the line names neither the count nor the next try")
    }

    @Test("the gap has one source: no fixed floor and no second record of failures", .needsTheSources)
    func theGapHasOneSource() throws {
        let text = try service()
        #expect(!text.contains("retryFloorSeconds"))
        #expect(!text.contains("failedAt"))
    }

    @Test("a cancelled run is no failure: it is told before anything is noted", .needsTheSources)
    func aCancellationIsNoFailure() throws {
        let text = try service()
        let report = try body(of: "    private func report(_ error: Error, surface: String) async {", in: text, length: 2_400)
        let cancel = try #require(report.range(of: "guard !error.isCancellation else {"))
        if let notes = report.range(of: ".failed(at:") { #expect(cancel.lowerBound < notes.lowerBound) }
        #expect(report.contains("states[surface] = .failed"), "a surface without a stock still fails with its sentence")
        #expect(report.contains("states[surface] = .ready(kept.entries.count)"), "a surface with a stock still shows it")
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
        func archiveSince(query: String, watermark: String) async throws -> CatalogStockFetch.Slice { try fail() }
        func gutenbergStock(partial: CatalogStockFetch.DumpPartial) async throws -> [CatalogStockEntry] { try fail() }
        func gutenbergPopularityPage(_ page: Int) async throws -> (counts: [String: Int], hasMore: Bool) { try fail() }
    }

    /// The clock of the service, moved by the witness.
    final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }

    /// A service over the failing network, on Wi-Fi, with its own record
    /// of the gap and its own surface; the stock file goes afterwards.
    @MainActor
    private func driven(keptStock: Bool,
                        _ body: (CatalogStockService, FailingFetch, Clock, String, UserDefaults) async -> Void) async throws {
        let surface = "seam-\(UUID().uuidString)"
        let suite = "CatalogStockSeam-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: CatalogStockStore.fileURL(surface: surface))
        }
        if keptStock {
            let entry = CatalogStockEntry(id: "a", title: "a", creator: nil, subjects: ["fiction"],
                                          downloads: 1, licenseurl: nil, year: nil)
            #expect(CatalogStockStore.shared.save(CatalogStock(surface: surface, takenAt: 1, entries: [entry])))
        }
        let fetch = FailingFetch()
        let clock = Clock()
        let service = CatalogStockService(fetch: fetch, onWiFi: { true }, retryDefaults: defaults, now: { clock.now })
        await body(service, fetch, clock, surface, defaults)
    }

    @Test("with a kept stock a failed update shows the stock, notes the gap, and an occasion in the gap fetches nothing") @MainActor
    func aKeptStockInTheGap() async throws {
        try await driven(keptStock: true) { service, fetch, _, surface, defaults in
            await service.ensureStock(surface: surface, archiveQuery: "collection:test")
            #expect(fetch.calls == 1, "the precondition: the update was asked")
            #expect(CatalogStockRetry.load(surface: surface, defaults: defaults).failures == 1, "the failure with a kept stock is not noted")
            #expect(service.state(surface) == .ready(1), "a failed update hides the kept stock")
            await service.ensureStock(surface: surface, archiveQuery: "collection:test")
            #expect(fetch.calls == 1, "an occasion in the gap fetched")
            #expect(service.state(surface) == .ready(1), "the gap leaves the surface without the kept stock")
        }
    }

    @Test("without a stock a failed first fetch says it, and an occasion in the gap fetches nothing") @MainActor
    func noStockInTheGap() async throws {
        try await driven(keptStock: false) { service, fetch, _, surface, _ in
            await service.ensureStock(surface: surface, archiveQuery: "collection:test")
            #expect(service.state(surface) == .failed)
            await service.ensureStock(surface: surface, archiveQuery: "collection:test")
            #expect(fetch.calls == 1, "an occasion in the gap fetched")
            #expect(service.state(surface) == .failed, "the gap leaves the surface without the sentence")
        }
    }

    @Test("after the gap the next occasion asks once") @MainActor
    func afterTheGapItAsksOnce() async throws {
        try await driven(keptStock: true) { service, fetch, clock, surface, _ in
            await service.ensureStock(surface: surface, archiveQuery: "collection:test")
            clock.now = clock.now.addingTimeInterval(CatalogStockRetry.gap(afterFailures: 1) + 1)
            await service.ensureStock(surface: surface, archiveQuery: "collection:test")
            #expect(fetch.calls == 2, "after the gap: \(fetch.calls) fetches")
        }
    }
}
#endif
