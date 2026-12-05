// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Which kept write of the stand store a new one replaces while the table
/// does not read. Empty shell.
nonisolated enum HeldWrites {
    enum Kind: Sendable, Equatable {
        /// A position of the player's tick (`ListeningStore.record`).
        case record
        /// What this device pushed (`ListeningStore.noteFlushed`).
        case flushed
        /// Every other write: store, move, started form, cleared backup.
        case other
    }

    /// A kept write as far as the rule cares: its kind and the titles it
    /// touches (a move touches two).
    struct Mark: Sendable, Equatable {
        var kind: Kind
        var titles: [String]
    }

    /// The index of the kept write that `new` replaces in `marks`, or nil
    /// when it is appended. Empty shell.
    static func replaced(by new: Mark, in marks: [Mark]) -> Int? {
        nil
    }
}
