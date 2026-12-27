// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What the rows of this device hold that was counted under another device
/// id. A backup brings the rows to a new device and never the id, and the
/// pot under the old id stays at the carrier: sent once more under the new
/// id, every second from before counted twice.
///
/// What was counted under an id stays the pot of that id, and the new id
/// begins at nothing. Shown and sent, the larger value per day and title of
/// here and there counts for it, so nothing is lost where the old id never
/// reached the carrier, and nothing counts twice where it did. One per
/// account, beside the rows, so it travels with them.
nonisolated struct FormerPots: Codable, Equatable {
    /// The id the rows are counted under now. Nil where nobody noted one: a
    /// stock from before this note, or an id left to another device.
    var countedUnder: String?
    /// What was counted under each id before.
    var pots: [String: ListeningStatsData] = [:]

    /// All that was counted under other ids, per key the sum.
    var sum: ListeningStatsData {
        pots.values.reduce(ListeningStatsData()) { ListeningStatsSync.combined($0, $1, ListeningStatsSync.adding) }
    }

    /// The part of the stock counted under the id of now.
    func own(of stock: ListeningStatsData) -> ListeningStatsData {
        pots.isEmpty ? stock : ListeningStatsSync.above(sum, in: stock)
    }

    /// The note once the device has the id `id`; `stock` is what was counted
    /// before it. Without a noted id the stock counts for `id`, as it always
    /// did. An id that comes back takes its own part back.
    func settled(stock: ListeningStatsData, under id: String) -> FormerPots {
        guard let before = countedUnder, before != id else { return FormerPots(countedUnder: id, pots: pots) }
        var next = self
        next.pots[before] = ListeningStatsSync.combined(own(of: stock), pots[before] ?? ListeningStatsData(), max)
        next.pots[id] = nil
        next.countedUnder = id
        return next
    }

    /// The pots of the other devices, with what is known here of the ids before.
    func shown(over there: [String: ListeningStatsData]) -> [String: ListeningStatsData] {
        there.merging(pots) { ListeningStatsSync.combined($0, $1, max) }
    }

    /// The pots the carrier holds less of than this device: what it has to
    /// hold for each such id. `limited` is what a pot may take there.
    func missing(there: [String: ListeningStatsData],
                 limited: (ListeningStatsData) -> ListeningStatsData) -> [String: ListeningStatsData] {
        pots.reduce(into: [:]) { out, entry in
            let held = there[entry.key] ?? ListeningStatsData()
            let whole = limited(ListeningStatsSync.combined(held, entry.value, max))
            if ListeningStatsSync.above(held, in: whole) != ListeningStatsData() { out[entry.key] = whole }
        }
    }

    /// Every pot in another form of its titles.
    func mapped(_ form: (ListeningStatsData) -> ListeningStatsData) -> FormerPots {
        FormerPots(countedUnder: countedUnder, pots: pots.mapValues(form))
    }
}
