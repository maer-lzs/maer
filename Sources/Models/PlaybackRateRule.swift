// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The speed a title loads at. A stub until it is built: today's order for
/// every title.
nonisolated enum PlaybackRateRule {
    static func atLoad(isMusic: Bool, remembered: Float?, showRate: Float?, fallback: Float) -> Float {
        remembered ?? showRate ?? fallback
    }
}
