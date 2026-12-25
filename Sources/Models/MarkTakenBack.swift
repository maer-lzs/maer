// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

/// The place a server gets when a person takes "finished" back.
nonisolated enum MarkTakenBack {
    /// Audiobookshelf calls an entry this close to its end finished by itself.
    static let finishesItself: Double = 10

    /// Close to the end the title is unheard, 0: every place there would be
    /// finished again. Before that a second less than `place`, because the
    /// same place again takes no mark back; `held`, the place this device
    /// last left there, is not named twice either.
    static func place(from place: Double, duration: Double, held: Double? = nil) -> Double {
        if duration > 0, duration - place < finishesItself { return 0 }
        let earlier = max(place - 1, 0)
        return earlier == held ? max(earlier - 1, 0) : earlier
    }
}
