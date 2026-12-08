// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The target of a skip, which the next fast skip counts from.
nonisolated enum SkipTarget {
    /// The place a skip of `seconds` from `start` lands, within the title:
    /// not before its start, not past its end where the length is known
    /// (`duration` above 0), so the next skip counts from where this one
    /// lands. Pure.
    static func next(from start: Double, by seconds: Double, duration: Double) -> Double {
        let target = start + seconds
        return max(0, duration > 0 ? min(target, duration) : target)
    }
}
