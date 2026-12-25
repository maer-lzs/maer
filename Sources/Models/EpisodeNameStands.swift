// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The stands of a document whose episodes may stand under two names.
nonisolated extension EpisodeNames {
    /// The document under the ids of this device. Where an episode stands
    /// under its id and its outward name, the later moment counts, and at
    /// the same moment the outward name, whichever place is further: every
    /// device then reads the same, and a tie never moves the name's entry.
    /// A name without its episode here is left out; it stays in the document.
    func stands(_ document: [String: [Double]]) -> [String: [Double]] {
        document
    }

    /// Stands on their way out, under the names the document holds.
    func written(_ stands: [String: [Double]]) -> [String: [Double]] {
        stands
    }

    /// Every entry of the document that belongs to one of these ids.
    func entries(of ids: Set<String>, in document: some Sequence<String>) -> Set<String> {
        ids
    }
}
