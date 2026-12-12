// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The one form of a time on screen, on every surface: m:ss below an hour,
/// h:mm:ss from an hour.
nonisolated enum ClockText {
    /// A position, cut to whole seconds. One the device cannot count, or
    /// one below zero, is the start. `alwaysHours` writes the hours even
    /// below one, for a report that lines its times up.
    static func position(_ seconds: Double, alwaysHours: Bool = false) -> String {
        guard seconds.isFinite, seconds >= 0, let whole = WholeNumber.of(seconds) else {
            return written(0, alwaysHours: alwaysHours)
        }
        return written(whole, alwaysHours: alwaysHours)
    }

    /// A length, rounded to whole seconds; an unknown or empty one is "".
    static func length(_ seconds: Double) -> String {
        guard seconds > 0, let whole = WholeNumber.of(seconds.rounded()) else { return "" }
        return written(whole, alwaysHours: false)
    }

    private static func written(_ whole: Int, alwaysHours: Bool) -> String {
        let h = whole / 3600, m = (whole % 3600) / 60, s = whole % 60
        return h > 0 || alwaysHours ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
