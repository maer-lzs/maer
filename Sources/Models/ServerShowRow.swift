// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Under which row of the statistics the seconds of a show stand.
nonisolated enum ServerShowRow {
    /// The one row of the shows of an Audiobookshelf nobody can tell apart.
    static let unnamed = ItemNamespace.absPodcasts

    static func of(_ showId: String, answered: Set<String>?, heardHere: Set<String>) -> String? { showId }
}
