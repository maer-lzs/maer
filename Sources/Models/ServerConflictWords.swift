// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What the question about a lower progress says: its title, its sentence
/// and its two buttons, from the saved and the current time.
nonisolated struct ServerConflictWords: Equatable, Sendable {
    let title: String
    let message: String
    /// The safe choice: back to the saved place, nothing written.
    let keep: String
    /// Writes the lower place.
    let setBack: String

    /// `clock` writes a time the way the player's clock does
    /// (`PlayerView.clock`); the caller hands it in, so the rule stays pure.
    static func of(saved: Double, current: Double, clock: (Double) -> String) -> ServerConflictWords {
        ServerConflictWords(
            title: String(localized: "Lower progress?"),
            message: String(localized: "Last saved: \(clock(saved)). Current: \(clock(current)). Nothing is overwritten without confirmation. Cancel jumps playback back to the saved position."),
            keep: String(localized: "Cancel"),
            setBack: String(localized: "Overwrite"))
    }
}
