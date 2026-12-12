// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A moment that arrives in seconds or in milliseconds since 1970 (a
/// server, a seed, a store), read by one threshold: from 1e11 it is
/// milliseconds, below it seconds. Milliseconds below 1e11 would lie before
/// 1974, seconds above it after the year 5000.
nonisolated enum EpochStamp {
    static let millisecondsFrom: Double = 100_000_000_000

    static func seconds(_ raw: Double) -> Double {
        raw >= millisecondsFrom ? raw / 1000 : raw
    }

    /// Milliseconds; a moment at or before 1970 is none.
    static func milliseconds(_ raw: Double) -> Double {
        guard raw > 0 else { return 0 }
        return raw < millisecondsFrom ? raw * 1000 : raw
    }
}
