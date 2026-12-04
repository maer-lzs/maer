// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// When a catalogue stock may ask its source again after failed updates,
/// per surface. Pure, apart from its place in the device's defaults.
///
/// A failed update used to leave a kept stock standing without a word on
/// the page and without any gap: every start and every opened page asked
/// the source again. Now the surface waits 15 min, then 1 h, then 6 h,
/// the same steps as the service's own fetch, with and without a kept
/// stock, and across a restart. A success ends the gap.
nonisolated struct CatalogStockRetry: Equatable, Sendable {
    /// Failed runs in a row.
    var failures: Int
    /// When the last of them failed.
    var lastFailure: Date?

    static let none = CatalogStockRetry(failures: 0, lastFailure: nil)

    /// The steps of the service's fetch (`BACKOFF_S`); the last one holds.
    static let steps: [TimeInterval] = [900, 3_600, 21_600]

    /// The gap after `failures` failed runs in a row.
    static func gap(afterFailures failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        return steps[min(failures, steps.count) - 1]
    }

    /// How long an occasion still waits; 0 when it may ask, never more than
    /// the step. A failure after now (the clock set back) counts as now: the
    /// record outlasts a restart, and a wait without a ceiling would hold
    /// the surface for as long as the clock was set back.
    func wait(now: Date) -> TimeInterval {
        guard let lastFailure else { return 0 }
        let since = max(0, now.timeIntervalSince(lastFailure))
        return max(0, Self.gap(afterFailures: failures) - since)
    }

    func mayAsk(now: Date) -> Bool { wait(now: now) == 0 }

    /// One more failed run.
    func failed(at date: Date) -> CatalogStockRetry {
        CatalogStockRetry(failures: failures + 1, lastFailure: date)
    }

    static func key(surface: String) -> String { "catalogStockRetry." + surface }

    /// The record of a surface, as the device keeps it. It never travels.
    /// An entry that does not read counts as no failure, and says so.
    static func load(surface: String, defaults: UserDefaults = AppStorageKeys.store) -> CatalogStockRetry {
        guard let stored = defaults.object(forKey: key(surface: surface)) else { return .none }
        guard let record = stored as? [String: Double],
              let failures = record["failures"].flatMap(WholeNumber.of), failures >= 1,
              let last = record["last"] else {
            Logger.library.notice("STOCK \(surface, privacy: .public) retry record unreadable; counted as no failure")
            return .none
        }
        return CatalogStockRetry(failures: failures, lastFailure: Date(timeIntervalSince1970: last))
    }

    /// Writes the record; a success (no failure) removes it.
    func store(surface: String, defaults: UserDefaults = AppStorageKeys.store) {
        guard failures > 0, let lastFailure else {
            defaults.removeObject(forKey: Self.key(surface: surface))
            return
        }
        defaults.set(["failures": Double(failures), "last": lastFailure.timeIntervalSince1970],
                     forKey: Self.key(surface: surface))
    }
}
