// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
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

    @Test("the gap sets the state a failure sets, and fetches nothing", .needsTheSources)
    func theGapSetsTheState() throws {
        let text = try service()
        let ensure = try body(of: "    func ensureStock(surface: String, archiveQuery: String?) async {", in: text)
        let gate = try #require(ensure.range(of: "if wait > 0 {"), "no gap in ensureStock")
        let rest = ensure[gate.upperBound...]
        let leave = try #require(rest.range(of: "return"), "the gap does not return")
        let branch = rest[..<leave.lowerBound]
        #expect(branch.contains("states[surface] = Self.shownAfterFailure(keptCount: kept(surface)?.stock.entries.count)"),
                "the gap leaves the surface without a state")
        #expect(!branch.contains("refresh(") && !branch.contains("firstFetch("), "the gap fetches")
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

    @Test("every run asks the gap before it fetches", .needsTheSources)
    func theServiceAsksBeforeItFetches() throws {
        let text = try service()
        // The top-up on cellular and the resumed popularity stand before the
        // fetch, so the stretch read is longer than the default.
        let ensure = try body(of: "    func ensureStock(surface: String, archiveQuery: String?) async {", in: text, length: 6_000)
        let asks = try #require(ensure.range(of: "CatalogStockRetry.load(surface: surface)"), "ensureStock does not read the gap")
        let fetch = try #require(ensure.range(of: "try await self.refresh(kept"))
        #expect(asks.lowerBound < fetch.lowerBound, "the gap is read after the fetch")
    }

    /// The case that asked without a gap: a kept stock. The branch for it
    /// returns early, so the failure must be noted before it.
    @Test("a failed update with a kept stock is noted, and the line names the count and the next try", .needsTheSources)
    func aFailureWithAKeptStockIsNoted() throws {
        let text = try service()
        let report = try body(of: "    private func report(_ error: Error, surface: String) {", in: text, length: 2_400)
        let keptBranch = try #require(report.range(of: "if let kept = store.load(surface: surface)"))
        let beforeKept = report[..<keptBranch.lowerBound]
        #expect(beforeKept.contains(".failed(at:"), "a failure with a kept stock is not noted")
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
        let report = try body(of: "    private func report(_ error: Error, surface: String) {", in: text, length: 2_400)
        let cancel = try #require(report.range(of: "guard !error.isCancellation else {"))
        if let notes = report.range(of: ".failed(at:") { #expect(cancel.lowerBound < notes.lowerBound) }
        #expect(report.contains("states[surface] = .failed"), "a surface without a stock still fails with its sentence")
        #expect(report.contains("states[surface] = .ready(kept.entries.count)"), "a surface with a stock still shows it")
    }
}
#endif
