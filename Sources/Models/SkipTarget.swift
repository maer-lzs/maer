// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The target of a skip, which the next fast skip counts from.
nonisolated enum SkipTarget {
    /// The place a skip of `seconds` from `start` lands, within the title:
    /// not before its start, not past its end, the bounds the seek keeps
    /// (`seek(to:)`), so the next skip counts from where this one lands. Pure.
    static func next(from start: Double, by seconds: Double, duration: Double) -> Double {
        start + seconds
    }
}
