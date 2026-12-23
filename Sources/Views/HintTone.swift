// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The colour of a hint in text: the hint line of a section, the guard note
/// of the sync history and the notes in text beside a row. In the light
/// appearance the system's orange reads 2.2:1 on white, too little for
/// text; the tone is that orange darkened in its own tone, one factor on
/// all channels, until it reads 4.5:1 on every light ground a hint stands
/// on, and no darker. In the dark appearance the system's orange reads
/// well and stays. Fence `OneFormFenceTests.theFormStandsInItsPlace`.
nonisolated enum HintTone {
    /// The grounds a hint stands on in the light appearance: the cell and
    /// the grey ground of a grouped list.
    static let lightGrounds: [[Double]] = [[1, 1, 1], [242.0 / 255, 242.0 / 255, 247.0 / 255]]

    /// The system's orange in the light appearance (#FF9500).
    static let systemLight: [Double] = [1, 149.0 / 255, 0]

    /// The tone as red, green and blue from 0 to 1 in the light appearance;
    /// nil in the dark one.
    static func tone(dark: Bool) -> [Double]? {
        guard !dark else { return nil }
        // The contrast grows as the factor falls; the largest factor that
        // reaches it on every ground keeps the tone as light as it may be.
        func reads(_ factor: Double) -> Bool {
            let rgb = systemLight.map { $0 * factor }
            let own = TextContrast.luminance(red: rgb[0], green: rgb[1], blue: rgb[2])
            return lightGrounds.allSatisfy { ground in
                let other = TextContrast.luminance(red: ground[0], green: ground[1], blue: ground[2])
                return (max(own, other) + 0.05) / (min(own, other) + 0.05) >= TextContrast.readable
            }
        }
        var low = 0.0, high = 1.0
        for _ in 0..<30 {
            let mid = (low + high) / 2
            if reads(mid) { low = mid } else { high = mid }
        }
        return systemLight.map { $0 * low }
    }

    /// The one colour of a hint: the tone in the light, the system's orange
    /// in the dark. Built outside the main actor: SwiftUI resolves a
    /// dynamic colour on its render thread.
    static let color: Color = {
        let light = tone(dark: false) ?? systemLight
        let lightColour = UIColor(red: light[0], green: light[1], blue: light[2], alpha: 1)
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? .systemOrange : lightColour
        })
    }()
}
