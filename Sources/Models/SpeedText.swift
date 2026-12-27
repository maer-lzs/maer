// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The one way the app writes a playback speed: with the decimal mark of the
/// language and at most two digits behind it ("1.25×", in German "1,25×").
nonisolated enum SpeedText {
    static func text(_ rate: Double, locale: Locale = .current) -> String {
        rate.formatted(.number.precision(.fractionLength(0...2)).locale(locale)) + "×"
    }
}
