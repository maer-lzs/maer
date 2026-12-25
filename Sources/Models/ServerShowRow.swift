// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Under which row of the statistics the seconds of a show stand. They are of
/// the account of the sync, which several people of one Audiobookshelf can
/// share, and carry no person: a show of that server is named only for who
/// has a place in it. Total counts every second.
nonisolated enum ServerShowRow {
    /// The one row of the shows of an Audiobookshelf nobody can tell apart.
    static let unnamed = ItemNamespace.absPodcasts

    /// `answered`: the shows the person has a place in by their server's last
    /// answer, nil before the first. `heardHere`: those this device keeps a
    /// stand or a hearing of, which are theirs too. Nil for no row: the show
    /// is another person's.
    static func of(_ showId: String, answered: Set<String>?, heardHere: Set<String>) -> String? {
        guard ItemNamespace.isABSPodcast(showId), !heardHere.contains(showId) else { return showId }
        guard let answered else { return unnamed }
        return answered.contains(showId) ? showId : nil
    }
}
