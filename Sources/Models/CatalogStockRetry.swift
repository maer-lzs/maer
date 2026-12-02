// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// When a catalogue stock may ask its source again after failed updates,
/// per surface. Pure, apart from its place in the device's defaults.
nonisolated struct CatalogStockRetry: Equatable, Sendable {
    /// Failed runs in a row.
    var failures: Int
    /// When the last of them failed.
    var lastFailure: Date?

    static let none = CatalogStockRetry(failures: 0, lastFailure: nil)

    /// The gap after `failures` failed runs in a row.
    static func gap(afterFailures failures: Int) -> TimeInterval {
        failures > 0 ? 30 : 0
    }

    /// How long an occasion still waits; 0 when it may ask.
    func wait(now: Date) -> TimeInterval {
        guard let lastFailure else { return 0 }
        return max(0, Self.gap(afterFailures: failures) - now.timeIntervalSince(lastFailure))
    }

    func mayAsk(now: Date) -> Bool { wait(now: now) == 0 }

    /// One more failed run.
    func failed(at date: Date) -> CatalogStockRetry {
        CatalogStockRetry(failures: failures + 1, lastFailure: date)
    }

    static func key(surface: String) -> String { "catalogStockRetry." + surface }

    static func load(surface: String, defaults: UserDefaults = .standard) -> CatalogStockRetry {
        .none
    }

    func store(surface: String, defaults: UserDefaults = .standard) {}
}
