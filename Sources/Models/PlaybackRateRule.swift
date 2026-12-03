// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The speed a title loads at. Music (`MediaFamily.isMusicByForm`, as the
/// player's tools decide it) plays at 1.0: the player shows no speed for
/// music, so the speed of books must never reach a song. Every other title
/// takes its remembered speed, then the speed of its show, then the
/// default. The remembered speed is only read, never deleted, so it counts
/// again when the same title loads as a book.
nonisolated enum PlaybackRateRule {
    /// The bounds of the speeds the app offers: the lowest and the highest
    /// step of its speed lists (a fence holds the lists to them).
    static let range: ClosedRange<Float> = 0.8...2.0

    /// A speed the player may take. The player takes any number (measured:
    /// 0 and -2 stop it while the app counts it as playing, 50 runs at
    /// 50), and a speed out of the sync or a store passes no menu. A number
    /// above 0 goes to the nearest bound, a wish too fast or too slow; 0, a
    /// negative, NaN and infinity are broken data, not a wish, and become
    /// 1.0. What is stored stays as it is.
    static func kept(_ rate: Float) -> Float {
        guard rate.isFinite, rate > 0 else { return 1.0 }
        return min(max(rate, range.lowerBound), range.upperBound)
    }

    static func atLoad(isMusic: Bool, remembered: Float?, showRate: Float?, fallback: Float) -> Float {
        if isMusic { return 1.0 }
        return kept(remembered ?? showRate ?? fallback)
    }
}
