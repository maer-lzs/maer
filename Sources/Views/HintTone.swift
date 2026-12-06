// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The colour of a hint in text: the hint line of a section, the guard note
/// of the sync history and the notes in text beside a row.
nonisolated enum HintTone {
    /// The grounds a hint stands on in the light appearance: the cell and
    /// the grey ground of a grouped list.
    static let lightGrounds: [[Double]] = [[1, 1, 1], [242.0 / 255, 242.0 / 255, 247.0 / 255]]

    /// The system's orange in the light appearance (#FF9500).
    static let systemLight: [Double] = [1, 149.0 / 255, 0]

    /// The tone as red, green and blue from 0 to 1 in the light appearance;
    /// nil in the dark one.
    static func tone(dark: Bool) -> [Double]? {
        nil
    }

    static var color: Color { .orange }
}
