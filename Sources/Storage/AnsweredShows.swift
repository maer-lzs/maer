// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The shows a person has a place in, as their Audiobookshelf last said.
@MainActor
final class AnsweredShows {
    static let shared = AnsweredShows()
    nonisolated static let documentName = "answered-shows"

    init(ablage: Ablage = .documents) {}

    func note(_ episodes: some Sequence<String>) {}

    func shows() -> Set<String>? { nil }
}
