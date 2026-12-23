// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Pure, testable ranking for the Home aggregation tab (Etappe 3). The Home tab
/// is a cross-section of the media libraries; its sections rank STRICTLY by
/// timestamp (no heuristics). This core merges id/timestamp pairs from several
/// sources; the view resolves the ids back to items via AppSession.
nonisolated enum HomeSections {
    /// Music never stands in "Continue": a server album, playlist or song
    /// lives in "Listen Again", with or without a position, so a title
    /// cannot flip between the two rows while its position travels. Spoken
    /// word stays. The ONE form question decides (`MediaFamily.isMusicByForm`)
    /// by the id alone. An archive album whose form only its stored mark
    /// knows counts as a reading here; the catalogue titles of "Continue"
    /// are decided where the mark is read (`ContinueSources.started`).
    static func continueAccepts(_ id: String) -> Bool {
        !MediaFamily.isMusicByForm(id, markedForm: nil)
    }

    /// The started titles "Continue" turns away, for "Listen Again": no
    /// exception for a playlist or any other form.
    static func turnedAway(_ started: [(id: String, ts: Double)]) -> Set<String> {
        Set(started.filter { !continueAccepts($0.id) }.map(\.id))
    }

    /// "Continue": the row's preview of ten and the full page's list, both
    /// from books and episodes only, so no music stream slips into them.
    static func continueRanking(books: [(id: String, ts: Double)], episodes: [(id: String, ts: Double)])
        -> (row: [String], all: [String]) {
        (byRecency([books, episodes], limit: 10), byRecency([books, episodes], limit: 200))
    }

    /// The started music "Listen Again" carries, as items, after the start
    /// page fetched what this session had not met yet (`ListenAgainFetch`).
    /// What still does not resolve stays out, and it is counted, never
    /// dropped silently.
    static func resolveStarted<Item>(_ ids: [String], resolve: (String) -> Item?)
        -> (items: [Item], missing: [String]) {
        var items: [Item] = []
        var missing: [String] = []
        for id in ids {
            if let item = resolve(id) { items.append(item) } else { missing.append(id) }
        }
        return (items, missing)
    }

    /// Newest-first, de-duplicated by id, capped. An id appearing in several
    /// sources keeps its most recent timestamp. Used for "Weiterhören" (by last
    /// played) and "Neu" (by added time).
    /// One clock for every source of a listening moment. The stores stamp
    /// in milliseconds; a server or a seed may hand over seconds. A row that
    /// ranks the two unnormalized would put every seconds entry last.
    static func normalizedMs(_ moment: Double) -> Double {
        ListeningMoment.normalizedMs(moment)
    }

    /// The ONE moment of an episode, for the row that ranks it and the card
    /// that names it: the newer of the local stand and the server stand,
    /// both on the ms clock. Two clocks at one tile put a title heard eight
    /// minutes ago on the other device behind one heard three hours ago.
    static func lastPlayedMs(local: Double, server: Double, playingNowMs: Double? = nil) -> Double {
        ListeningMoment.of(local: local, server: server, playingNowMs: playingNowMs)
    }

    static func byRecency(_ sources: [[(id: String, ts: Double)]], limit: Int) -> [String] {
        var best: [String: Double] = [:]
        for source in sources {
            for pair in source {
                best[pair.id] = max(best[pair.id] ?? -.greatestFiniteMagnitude, pair.ts)
            }
        }
        return RankedKeys.ranked(best)
        .prefix(limit)
        .map(\.key)
    }

    /// Fair round-robin merge of several already-ordered id lists, capped. Each
    /// source keeps its order and the sources alternate, so no single source
    /// starves the others. A pure recency sort let a music library with fresher
    /// timestamps take every slot ("Recently Added" showed only music). Used for
    /// "Recently Added" (books + albums).
    /// Generic: the catalog mix rows (podcast tab + start) interleave typed
    /// tiles through the same merge (`RoundRobin`).
    static func interleave<T>(_ sources: [[T]], limit: Int) -> [T] {
        RoundRobin.merge(sources, limit: limit)
    }
}
