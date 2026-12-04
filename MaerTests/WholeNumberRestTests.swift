// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Every whole number the app makes from a number of a server, a file or
/// another device asks `WholeNumber`; one it cannot count is none, and the
/// place says what stands instead. Serial, because two cases write the
/// stored skip intervals.
@Suite(.serialized)
struct WholeNumberRestTests {
    @Test("a log line says -1 for a number it cannot count, and cuts a decimal as before")
    func aLogLineSaysMinusOne() {
        #expect(WholeNumber.logged(1e30) == -1)
        #expect(WholeNumber.logged(.infinity) == -1)
        #expect(WholeNumber.logged(.nan) == -1)
        #expect(WholeNumber.logged(12.7) == 12)
    }

    @Test("the skip intervals come through their door: only the offered choices, else the standard")
    func theSkipIntervalComesThroughTheDoor() {
        let spoken = UserDefaults.standard.object(forKey: AppStorageKeys.skipInterval)
        let music = UserDefaults.standard.object(forKey: AppStorageKeys.musicSkipInterval)
        defer {
            UserDefaults.standard.set(spoken, forKey: AppStorageKeys.skipInterval)
            UserDefaults.standard.set(music, forKey: AppStorageKeys.musicSkipInterval)
        }
        for odd in [1e30, 7.0, -30.0, Double.infinity] {
            UserDefaults.standard.set(odd, forKey: AppStorageKeys.skipInterval)
            UserDefaults.standard.set(odd, forKey: AppStorageKeys.musicSkipInterval)
            #expect(AppStorageKeys.skipIntervalValue == 30, "\(odd)")
            #expect(AppStorageKeys.musicSkipIntervalValue == 10, "\(odd)")
        }
        UserDefaults.standard.set(60.0, forKey: AppStorageKeys.skipInterval)
        UserDefaults.standard.set(5.0, forKey: AppStorageKeys.musicSkipInterval)
        #expect(AppStorageKeys.skipIntervalValue == 60, "an offered choice stays")
        #expect(AppStorageKeys.musicSkipIntervalValue == 5)
    }

    @Test("an integer from the sync or the stored settings is whole or dropped, never cut silently")
    func aCarriedIntegerIsWholeOrNone() {
        #expect(MaerSyncChoiceWire.untagged(["i": NSNumber(value: 1e30)]) == nil, "dropped, not cut")
        #expect(MaerSyncChoiceWire.untagged(["i": NSNumber(value: 42)]) == .int(42))
        #expect(MaerSyncChoiceWire.untagged(["i": NSNumber(value: 1_733_300_000_000 as Int64)]) == .int(1_733_300_000_000),
                "a time in ms stays exact")
        let key = "wholeNumberRest-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.set(1e30, forKey: key)
        #expect(AppStorageKeys.int(key) == nil)
        UserDefaults.standard.set(12, forKey: key)
        #expect(AppStorageKeys.int(key) == 12)
        #expect(WholeNumber.of(NSNumber(value: Double.nan)) == nil)
        #expect(WholeNumber.of(NSNumber(value: Int64.max)) == Int(Int64.max), "an integer stays exact")
    }
}
#endif
