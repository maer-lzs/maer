// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// How long a title is, for what the player shows and for the question of
/// its end. A length comes from the title, its feed, its file, or an end that
/// was reached. Where the place runs past it and no file names another, what
/// is shown grows with the place: a number for the bar, and no length. By it
/// the title would stand at its end at every moment.
nonisolated struct TitleLength: Equatable, Sendable {
    /// What the bar and the clocks show; never less than the place.
    var shown: Double
    /// Whether `shown` only followed the place, so nobody knows the length.
    var onlyGrew = false

    /// After the clock was at `place`. `file` is the length the playing file
    /// names, not finite or 0 where it names none; one the place ran past is
    /// an estimate and no length either.
    func heard(to place: Double, file: Double) -> TitleLength {
        if file.isFinite, file > 0 {
            return TitleLength(shown: max(file, place), onlyGrew: place > file + ProgressMark.trueEndTolerance)
        }
        return place > shown ? TitleLength(shown: place, onlyGrew: true) : self
    }

    /// The length known while the title stands at `place`, 0 for none, which
    /// every reader of a length takes for unknown. A live stream has none.
    func known(at place: Double, isLive: Bool) -> Double {
        guard !isLive, !onlyGrew, shown > 0, place <= shown + ProgressMark.trueEndTolerance else { return 0 }
        return shown
    }
}
