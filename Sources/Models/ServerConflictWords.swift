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

    /// Whether a waiting question belongs to the title on screen; one of
    /// another title shows nothing.
    static func asks(conflictItemId: String?, shownItemId: String?) -> Bool { conflictItemId == shownItemId }

    /// `clock` writes a time the way the player's clock does
    /// (`ClockText.position`); the caller hands it in.
    static func of(saved: Double, current: Double, clock: (Double) -> String) -> ServerConflictWords {
        let savedText = clock(saved), currentText = clock(current)
        return ServerConflictWords(
            title: String(localized: "You were further along"),
            message: String(localized: "Saved is \(savedText), this device is at \(currentText)."),
            keep: String(localized: "Continue at \(savedText)"),
            setBack: String(localized: "Set back to \(currentText)"))
    }
}
