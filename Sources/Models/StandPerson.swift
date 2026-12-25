// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Whose stand of an Audiobookshelf episode an entry is.
nonisolated enum StandPerson {
    /// What Audiobookshelf said about an episode in this run.
    enum ServerWord: Equatable, Sendable {
        case unanswered
        /// The moment of the place it holds; nil where it holds none.
        case holds(Double?)
    }

    static func number(ofUser id: String?) -> Double? { nil }
    static func number(in entry: [Double]) -> Double? { nil }
    static func now(for itemId: String, in defaults: UserDefaults) -> Double? { nil }
}
