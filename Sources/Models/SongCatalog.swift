// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Every song of one Subsonic server, kept on the device. The
/// Subsonic interface has no sorted list of all songs: `search3` with an
/// empty query hands them out in the server's own order, so the list is
/// loaded once, sorted here, and afterwards only what is new is added.
nonisolated struct SongCatalog: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let id: String
        let title: String?
        let artist: String?
        let album: String?
        let albumId: String?
        let duration: Int?
        let created: String?
        let played: String?
        let playCount: Int?
        /// The cover id the server names for the song (`coverArt`); nil in
        /// a list kept without it, until the list is loaded again.
        var coverArt: String? = nil
    }

    var entries: [Entry]
    /// When the list was last loaded WHOLE, in seconds since 1970. The page
    /// says it, so an old list is never mistaken for today's.
    var wholeAt: Double
    /// The server's song count and last scan when the list was taken or
    /// last added to: unchanged means nothing can be new.
    var serverCount: Int?
    var serverLastScan: String?
    /// How many whole lists in a row came back short against the server's
    /// count and were not taken; nil in a list kept before it was counted.
    var shortWholes: Int? = nil
    /// Songs were added and the list still holds fewer than the server
    /// counts: a song was missed, and the next run loads the list whole
    /// instead of taking the equal count for current. Nil in a list kept
    /// before it was marked.
    var shortOfCount: Bool? = nil
    /// The music folders the list was read from, sorted; nil for the whole
    /// server, and in a list kept before it was noted.
    var folders: [String]? = nil
}

/// What to do with a kept song list before answering. Pure.
nonisolated enum SongCatalogRule {
    enum Step: Equatable {
        /// The kept list stands.
        case keep
        /// Load every song again.
        case whole
        /// Ask for the albums added since the newest song the list holds.
        case addNew(since: Double)
    }

    /// Whether a fetched list takes the place of the one held: `fetched`
    /// songs came back, the server counts `serverCount` (nil when it did
    /// not say).
    /// A list that holds less than the server counts, beyond one in a
    /// hundred, broke off early (a page came back short) and does not
    /// replace the held one. The hundredth allows for songs the count holds
    /// and the search does not give. Before, any list replaced the held one.
    static func replaces(fetched: Int, serverCount: Int?) -> Bool {
        guard let serverCount, serverCount > 0 else { return true }
        return fetched * 100 >= serverCount * 99
    }

    /// A whole list against the held one: whether it replaces it, and how
    /// many short whole lists stand in a row after it. `shortBefore` is the
    /// count before this list.
    /// A full list takes the place and counts from nothing; a short one is
    /// counted, and the third in a row takes the place: a server whose
    /// search always gives less than its count would keep its old list for
    /// good otherwise.
    static func afterWhole(fetched: Int, serverCount: Int?, shortBefore: Int) -> (replaces: Bool, short: Int) {
        guard !replaces(fetched: fetched, serverCount: serverCount) else { return (true, 0) }
        let short = shortBefore + 1
        return short >= shortWholesTaken ? (true, 0) : (false, short)
    }

    /// Whether a kept list was read from the folders asked now (sorted,
    /// empty for the whole server). One read from others is no answer and
    /// is loaded whole again.
    static func fits(_ kept: SongCatalog, folders: [String]) -> Bool {
        (kept.folders ?? []) == folders
    }

    /// The short whole lists in a row after which the next one is taken.
    static let shortWholesTaken = 3

    /// Whether a list fetched for the server named `fetchedFor` lands while
    /// the provider's server is named `current`: only under its own server.
    /// Before, a list fetched before a change of server landed under the
    /// new one's name.
    static func lands(fetchedFor: String, current: String) -> Bool {
        fetchedFor == current
    }

    /// How old a whole list may get before it is loaded whole again. The
    /// play counts and dates in it only change with a whole load, and a
    /// deleted song only leaves with one.
    static let wholeEveryDays = 7

    /// - Parameters:
    ///   - kept: the list on the device, nil when there is none.
    ///   - count, lastScan: the server's `getScanStatus` now; nil when it
    ///     could not be asked or does not say.
    static func step(kept: SongCatalog?, count: Int?, lastScan: String?, now: Double) -> Step {
        guard let kept, !kept.entries.isEmpty else { return .whole }
        if now - kept.wholeAt >= Double(wholeEveryDays) * 86_400 { return .whole }
        if kept.shortOfCount == true { return .whole }
        // A server that cannot say what changed is asked again in full
        // after a day; before that the list stands.
        guard let count else { return now - kept.wholeAt >= 86_400 ? .whole : .keep }
        if count == kept.serverCount, lastScan == kept.serverLastScan { return .keep }
        // Fewer songs than before: something left, and only a whole load
        // finds out what.
        if let before = kept.serverCount, count < before { return .whole }
        guard let newest = newestAdded(kept) else { return .whole }
        return .addNew(since: newest)
    }

    /// The newest `created` the list holds, the watermark for adding.
    static func newestAdded(_ catalog: SongCatalog) -> Double? {
        catalog.entries.compactMap { SongOrder.seconds($0.created) }.max()
    }

    /// The list with new songs added; a song already there is replaced by
    /// its new form. The order of `entries` does not matter, the page sorts.
    static func adding(_ fresh: [SongCatalog.Entry], to catalog: SongCatalog,
                       count: Int?, lastScan: String?) -> SongCatalog {
        var byId = Dictionary(catalog.entries.map { ($0.id, $0) }) { first, _ in first }
        for entry in fresh { byId[entry.id] = entry }
        var next = catalog
        next.entries = byId.values.sorted { $0.id < $1.id }
        next.serverCount = count
        next.serverLastScan = lastScan
        // The count is taken as the server says it; a list short of it is
        // marked, so the equal count does not stand for current next time.
        // The count is the whole server's and says nothing about a list of
        // some of its folders.
        if next.folders == nil, let count, next.entries.count < count { next.shortOfCount = true }
        return next
    }

    /// A whole load that lost entries for want of an id is not the whole
    /// list: it adds to the kept one and removes nothing, and the kept one
    /// keeps its date (`wholeAt`). Without a kept list it is taken, dated
    /// never, so the next run loads whole again. Nil when nothing was lost:
    /// the whole list then goes its usual way (`afterWhole`).
    static func afterDroppedWhole(_ fresh: [SongCatalog.Entry], dropped: Int, kept: SongCatalog?,
                                  count: Int?, lastScan: String?) -> SongCatalog? {
        guard dropped > 0 else { return nil }
        guard let kept else {
            return SongCatalog(entries: fresh, wholeAt: 0, serverCount: count, serverLastScan: lastScan)
        }
        return adding(fresh, to: kept, count: count, lastScan: lastScan)
    }
}
