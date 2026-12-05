// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The dark layer between the glass of the bar, the mini player and the
/// search button and what they carry. In the dark appearance the glass
/// alone lets light covers through so far that white words on it fell to
/// 2.47:1 at the worst point measured; a black layer of `darkOpacity`
/// carries them past 4.5:1 there (at least 0.28 by the measurement, with
/// room). The light appearance keeps the glass as it is.
nonisolated enum GlassScrim {
    static let darkOpacity = 0.35

    static func opacity(dark: Bool) -> Double { dark ? darkOpacity : 0 }
}
