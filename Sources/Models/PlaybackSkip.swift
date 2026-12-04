// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// How far a skip jumps. Spoken word (books, podcasts) and music are two
/// habits: a sentence missed wants thirty seconds back, a song wants ten.
/// The choice is remembered per habit, so a song never resets the book.
nonisolated enum PlaybackSkip {
    enum Content: Sendable, Equatable {
        case spokenWord
        case music
    }

    /// The habit an item belongs to: music by family, and a catalogue item
    /// that is music by form (an album, a song), everything else spoken word.
    /// `markedForm` is the form the player knows for the title
    /// (`PlayerViewModel.playingForm`); a catalogue album needs it.
    static func content(forItemId id: String, markedForm: ProgressMark.StartedForm? = nil) -> Content {
        MediaFamily.isMusicByForm(id, markedForm: markedForm) ? .music : .spokenWord
    }

    static func standardInterval(for content: Content) -> Double {
        switch content {
        case .spokenWord: return 30
        case .music: return 10
        }
    }

    /// The choices the settings offer; each has an SF Symbol of its own.
    static func options(for content: Content) -> [Double] {
        switch content {
        case .spokenWord: return [15, 30, 60]
        case .music: return [5, 10, 15, 30]
        }
    }

    /// A stored interval as the player takes it: an offered choice stays,
    /// anything else (never set, written by another device, not finite)
    /// is the standard. The choices were always the same, so no person's
    /// choice is lost.
    static func chosen(_ stored: Double?, for content: Content) -> Double {
        guard let stored, options(for: content).contains(stored) else { return standardInterval(for: content) }
        return stored
    }
}
