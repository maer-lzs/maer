// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a surface knows of its kept catalogue stock: held with its entries,
/// still loading, none, or a file that does not read. Unknown is never
/// none: a file that stands and is not read yet is loading.
nonisolated enum KeptRead: Equatable, Sendable {
    case held(entries: Int)
    case loading
    case none
    case unreadable

    /// What a surface shows in place of its shelves.
    enum Placeholder: Equatable, Sendable {
        /// The placeholder of a load.
        case loading
        /// The stock does not read.
        case unreadable
        /// No stock: the surface decides as it did without one.
        case asToday
        /// The stock answers: no placeholder.
        case hidden
    }

    static func of(heldEntries: Int?, fileStands: Bool, loading: Bool, unreadable: Bool) -> KeptRead {
        .none
    }

    static func placeholder(_ read: KeptRead) -> Placeholder {
        .asToday
    }

    /// The id of a task that runs on the count of a held stock: the count
    /// once held, -1 otherwise, so the task never runs with a count it does
    /// not have.
    static func entriesKey(_ read: KeptRead) -> Int {
        0
    }
}
