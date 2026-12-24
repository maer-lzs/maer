// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A title that starts over, before anybody heard anything of it.
extension PlayerViewModel {
    /// Whether the loaded title starts over and nothing of it was heard yet.
    var startsOverUnheard: Bool { startOverHeard != nil }

    /// The clock played on to `place`.
    func startOverSounds(to place: Double) {}

    /// The title that starts over begins at a place the person chose with the
    /// open.
    func startOver(at place: Double) async { await seek(to: place) }

    /// The person starts the loaded title over; what plays it comes after.
    func startOver() async { await seek(to: 0) }
}
