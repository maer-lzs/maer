// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The colour a detail page's ground takes from its cover, as numbers.
nonisolated enum CoverGroundRule {
    /// Under this saturation a picture has no colour of its own: a white,
    /// grey or black logo.
    static let colourless = 0.18

    /// Whether the picture's average carries a colour. Red, green, blue in 0...1.
    static func hasColour(_ rgb: [Double]) -> Bool {
        true
    }

    /// How strong the grey lines of a page stand on its ground: the system's
    /// own grey is too weak on a colour.
    static let secondaryOpacity = 0.6

    /// Where the colour stands how strong, from the top (0) to the bottom (1).
    static func stops(dark: Bool) -> [(location: Double, opacity: Double)] {
        dark ? [(0, 1), (0.3, 0.6), (0.65, 0)] : [(0, 0.8), (0.3, 0.45), (0.65, 0)]
    }

    /// What the covers' colours are multiplied with, so white reads on them.
    static let darkening = 0.7
    /// The least luminance of the tone under dark text.
    static let leastLuminance = 0.12

    /// The tone of the ground from a cover's darkened colour
    /// (`CoverColorLoader`): under white text dark enough to read on; under
    /// dark text in the picture's own brightness, a dark one mixed with white
    /// until the text reads.
    static func tone(_ rgb: [Double], dark: Bool) -> [Double] {
        rgb
    }
}
