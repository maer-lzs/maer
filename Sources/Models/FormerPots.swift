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
/// begins at nothing. Shown, the larger value per day and title of here and
/// there counts for it. Sent it is only where nothing stands under the old
/// id: a pot that stands is the other device's alone. One per account,
/// beside the rows, so it travels with them.
nonisolated struct FormerPots: Codable, Equatable {
    /// The id the rows are counted under now. Nil where nobody noted one: a
    /// stock from before this note, or an id left to another device.
    var countedUnder: String?
    /// What was counted under each id before.
    var pots: [String: ListeningStatsData] = [:]
    /// The stock as the first start without a lasting id found it, kept until
    /// an id comes: what is counted meanwhile is no longer of the id before.
    var stockBeforeId: ListeningStatsData?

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
        next.stockBeforeId = nil
        next.pots[before] = ListeningStatsSync.combined(own(of: stockBeforeId ?? stock), pots[before] ?? ListeningStatsData(), max)
        next.pots[id] = nil
        next.countedUnder = id
        return next
    }

    /// The pots of the other devices, with what is known here of the ids before.
    func shown(over there: [String: ListeningStatsData]) -> [String: ListeningStatsData] {
        there.merging(pots) { ListeningStatsSync.combined($0, $1, max) }
    }

    /// The pots of ids nothing stands under at the carrier. One that stands
    /// is left alone, also where it holds less: the device it belongs to can
    /// be in use, has sent more than was read here, and takes a pot that
    /// grows under its id for another device's.
    func unsent(there: [String: ListeningStatsData]) -> [String: ListeningStatsData] {
        pots.filter { there[$0.key] == nil && $0.value != ListeningStatsData() }
    }

    /// Every pot in another form of its titles.
    func mapped(_ form: (ListeningStatsData) -> ListeningStatsData) -> FormerPots {
        FormerPots(countedUnder: countedUnder, pots: pots.mapValues(form), stockBeforeId: stockBeforeId.map(form))
    }
}
