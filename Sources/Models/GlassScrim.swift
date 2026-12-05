// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The dark layer between the glass of the bar, the mini player and the
/// search button and what they carry.
nonisolated enum GlassScrim {
    static let darkOpacity = 0.0

    static func opacity(dark: Bool) -> Double { 0 }
}
