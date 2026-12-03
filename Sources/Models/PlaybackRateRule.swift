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
    /// The bounds of the speeds the app offers.
    static let range: ClosedRange<Float> = 0.8...2.0

    /// A speed the player may take.
    static func kept(_ rate: Float) -> Float { rate }

    static func atLoad(isMusic: Bool, remembered: Float?, showRate: Float?, fallback: Float) -> Float {
        if isMusic { return 1.0 }
        return remembered ?? showRate ?? fallback
    }
}
