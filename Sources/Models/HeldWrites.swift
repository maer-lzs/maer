// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Which kept write of the stand store a new one replaces while the table
/// does not read. The player records every five seconds, so a lasting
/// failure would keep one write per tick without end. A tick sets the title's
/// position and a flush its pushed mark, each whole, so the last of either
/// kind says what the earlier ones said; they are replaced as long as no
/// other write of the same title stands between. A store, a move or a
/// started form between keeps everything before it, since it changes what
/// a later write meets. Pure; the bound is per title, and the replay gives
/// the stand an unbroken table would hold.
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
    /// when it is appended. Searched from the newest back: writes of other
    /// titles and the other replaceable kind of the same title are passed,
    /// any other write of the title ends the search.
    static func replaced(by new: Mark, in marks: [Mark]) -> Int? {
        guard new.kind != .other, new.titles.count == 1, let title = new.titles.first else { return nil }
        for index in marks.indices.reversed() {
            let mark = marks[index]
            guard mark.titles.contains(title) else { continue }
            if mark.kind == new.kind && mark.titles.count == 1 { return index }
            if mark.kind == .other { return nil }
        }
        return nil
    }
}
