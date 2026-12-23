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

    /// Two devices with two days of Int.max each and a title and a station
    /// of Int.max: any sum past the rule stops the test or reads too much.
    @Test("every sum of foreign seconds holds pots of Int.max: the merge, the overview and the pot taken back under a held start")
    func everySumGoesThroughTheRule() throws {
        let huge = ListeningStatsData(secondsPerDay: ["d1": Int.max, "d2": Int.max],
                                      secondsPerItem: ["book": Int.max, "radio:rb:a": Int.max, "radio:rb:b": Int.max])
        let local = ListeningStatsData(secondsPerDay: ["d1": 100], secondsPerItem: ["book": 100])
        let day = ListeningStatsSync.secondsPerDayLimit

        let merged = ListeningStatsSync.merged(local: local, ownDeviceId: "A", foreign: ["B": huge, "C": huge])
        #expect(merged.secondsPerDay == ["d1": 100 + 2 * day, "d2": 2 * day])
        #expect(merged.secondsPerItem["book"] == 100 + 4 * day, "a title counts more than its pot's days")

        let lines = ListeningStatsSync.overview(pots: ["B": huge, "C": huge], ownDeviceId: "A")
        #expect(lines.map(\.daySeconds) == [2 * day, 2 * day])
        #expect(lines.map(\.radioSeconds) == [4 * day, 4 * day], "a station counts more than its pot's days")

        let added = try #require(ListeningStatsSync.addedHeldPot(own: local, pot: huge))
        #expect(added.secondsPerDay == ["d1": 100 + day, "d2": day])
        #expect(added.secondsPerItem["book"] == 100 + 2 * day)

        // The device's own number near the limit: the sum stays there.
        let full = ListeningStatsData(secondsPerDay: ["d1": Int.max], secondsPerItem: ["book": Int.max])
        #expect(ListeningStatsSync.merged(local: full, ownDeviceId: "A", foreign: ["B": huge]).secondsPerDay["d1"] == Int.max)
        #expect(ListeningStatsSync.addedHeldPot(own: full, pot: huge)?.secondsPerItem["book"] == Int.max)
    }

    @Test("the own pot taken back at a start is held to what can be true, like a foreign one")
    func theOwnPotIsBoundedToo() throws {
        let pot = ListeningStatsData(secondsPerDay: ["2026-10-03": Int.max, "2026-10-04": 120], secondsPerItem: ["radio:rb:x": Int.max])
        let taken = try #require(ListeningStatsSync.adoptedOwnPot(takesBack: true, own: ListeningStatsData(), pot: pot))
        #expect(taken.secondsPerDay == ["2026-10-03": ListeningStatsSync.secondsPerDayLimit, "2026-10-04": 120])
        #expect(taken.secondsPerItem == ["radio:rb:x": ListeningStatsSync.secondsPerDayLimit + 120])
    }

}
#endif
