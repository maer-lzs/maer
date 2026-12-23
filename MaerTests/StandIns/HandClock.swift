// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization

/// The one clock a test moves by hand. The app asks its clocks in three
/// forms; each is one property here, handed in where the app takes `now:` or
/// `clock:`. Nothing waits: a limit of the app passes with `advance`.
nonisolated final class HandClock: Sendable {
    private let moment: Mutex<Date>

    init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) { moment = Mutex(start) }

    var now: Date { moment.withLock { $0 } }

    func advance(_ seconds: TimeInterval) { moment.withLock { $0 += seconds } }

    /// For a seam `() -> Date`.
    var date: @Sendable () -> Date { { [self] in now } }
    /// For a seam `() -> Double` in seconds since 1970.
    var seconds: @Sendable () -> Double { { [self] in now.timeIntervalSince1970 } }
    /// For a seam `() -> Double` in milliseconds since 1970.
    var milliseconds: @Sendable () -> Double { { [self] in now.timeIntervalSince1970 * 1000 } }
}
#endif
