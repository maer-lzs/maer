// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The pots of other devices come from the cloud undecoded-checked and were
/// summed with `+`: one value near Int.max in one device's pot stopped every
/// device that read it. A foreign value is now held to what can be true (a
/// day has 86 400 seconds, a title no more than its pot's days, nothing
/// below zero) and every sum saturates.
struct StatsPotBoundsTests {
    @Test("a foreign pot holding Int.max merges without stopping the app, held to a day and to its days")
    func aHugePotMerges() {
        let local = ListeningStatsData(secondsPerDay: ["2026-12-01": 100], secondsPerItem: ["book": 100])
        let huge = ListeningStatsData(secondsPerDay: ["2026-12-01": Int.max], secondsPerItem: ["book": Int.max])
        let merged = ListeningStatsSync.merged(local: local, ownDeviceId: "A", foreign: ["B": huge])
        #expect(merged.secondsPerDay["2026-12-01"] == 100 + 86_400)
        #expect(merged.secondsPerItem["book"] == 100 + 86_400)
    }

    @Test("a negative foreign value counts as nothing")
    func aNegativeValueCountsNothing() {
        let local = ListeningStatsData(secondsPerDay: ["2026-12-01": 100], secondsPerItem: ["book": 100])
        let negative = ListeningStatsData(secondsPerDay: ["2026-12-01": -50], secondsPerItem: ["book": -50])
        let merged = ListeningStatsSync.merged(local: local, ownDeviceId: "A", foreign: ["B": negative])
        #expect(merged.secondsPerDay["2026-12-01"] == 100)
        #expect(merged.secondsPerItem["book"] == 100)
    }

    @Test("the overview of a pot holding Int.max is held as well")
    func theOverviewIsHeld() {
        let huge = ListeningStatsData(secondsPerDay: ["2026-12-01": Int.max, "2026-12-02": Int.max],
                                      secondsPerItem: ["book": Int.max])
        let lines = ListeningStatsSync.overview(pots: ["B": huge], ownDeviceId: "A")
        #expect(lines.first?.daySeconds == 2 * 86_400)
    }

    @Test("pots within the bounds sum as before")
    func soundPotsSumAsBefore() {
        let local = ListeningStatsData(secondsPerDay: ["d1": 600], secondsPerItem: ["x": 600])
        let b = ListeningStatsData(secondsPerDay: ["d1": 300, "d2": 1_200], secondsPerItem: ["x": 300, "y": 1_200])
        let c = ListeningStatsData(secondsPerDay: ["d2": 60], secondsPerItem: ["y": 60])
        let merged = ListeningStatsSync.merged(local: local, ownDeviceId: "A", foreign: ["A": b, "B": b, "C": c])
        #expect(merged.secondsPerDay == ["d1": 900, "d2": 1_260], "the own mirror counted or a sum changed")
        #expect(merged.secondsPerItem == ["x": 900, "y": 1_260])
    }

    @Test("every sum of foreign seconds goes through the rule", .needsTheSources)
    func everySumGoesThroughTheRule() throws {
        let sync = try FetchAnswerTests.squeezedSource("Sources/Models/ListeningStatsSync.swift")
        #expect(!sync.contains("+= seconds"), "a foreign second is added unchecked")
        #expect(!sync.contains(".values.reduce(0, +)"), "a foreign pot is summed unchecked")
        #expect(sync.components(separatedBy: "plausible(").count - 1 >= 3, "merged or overview reads a pot past the rule")
    }

    /// The sums by merging that add the device's own seconds, per function,
    /// with why: none of them reads a pot from the cloud. `addedHeldPot`
    /// left the stock on 07.12.2026: its pot comes from the cloud and goes
    /// through `plausible` and `adding` now.
    nonisolated static let ownSumStock: [String: (count: Int, reason: String)] = [
        "rebuilt": (2, "the rows read late, added to what this run counted"),
    ]

    /// The sums by merging in `code`, per function they stand in.
    nonisolated static func sumMerges(in code: String) -> [String: Int] {
        var found: [String: Int] = [:]
        for part in code.components(separatedBy: "static func ").dropFirst() {
            let name = String(part.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
            let count = part.matches(of: #/uniquingKeysWith:\s*\+/#).count
            if count > 0 { found[name, default: 0] += count }
        }
        return found
    }

    @Test("a sum by merging stands only where the device adds its own seconds, in both directions", .needsTheSources)
    func everySumByMergingIsOwn() throws {
        let sync = try FetchAnswerTests.squeezedSource("Sources/Models/ListeningStatsSync.swift")
        #expect(Self.sumMerges(in: sync) == Self.ownSumStock.mapValues(\.count), "a sum by merging outside the stock or left it")
        // Calibration: the form with a sum counts, the larger value does not.
        let probe = "static func a() { x.merging(y, uniquingKeysWith: +) } static func b() { x.merging(y, uniquingKeysWith: max) }"
        #expect(Self.sumMerges(in: probe) == ["a": 1])
    }
}
#endif
