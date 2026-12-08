// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The episodes a show page shows while its list is collapsed, so what
/// stands below the list (the similar shows) is reached on a long feed.
nonisolated enum EpisodeCollapse {
    /// The episodes collapsed on a narrow page.
    static let compactLimit = 10
    /// The episodes collapsed on a wide page.
    static let regularLimit = 20

    /// Whether a list of `count` episodes collapses: only when more than two
    /// would stay hidden, so the button never stands for one or two rows.
    /// Pure.
    static func collapses(count: Int, limit: Int) -> Bool {
        count > limit + 2
    }

    /// The episodes shown: collapsed, the first `limit` and the playing one
    /// wherever it stands; expanded, or a list that does not collapse, all of
    /// them. Pure.
    static func shown<Item: Identifiable>(_ items: [Item], expanded: Bool, limit: Int,
                                          playingId: Item.ID?) -> [Item] {
        guard !expanded, collapses(count: items.count, limit: limit) else { return items }
        let first = Array(items.prefix(limit))
        guard let playingId, !first.contains(where: { $0.id == playingId }),
              let playing = items.first(where: { $0.id == playingId }) else { return first }
        return first + [playing]
    }
}
