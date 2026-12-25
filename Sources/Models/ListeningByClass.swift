// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// "What do I really listen to a lot". Per class, derived at ONE place.
///
/// Two answers, each said where it is shown. The recommendation seed sums
/// the stored positions, because it holds for the past too. The statistics
/// sum the measured seconds per title, the counter Total sums by day, so
/// their shows never add up above Total.
nonisolated enum ListeningByClass {

    /// Seconds per podcast SHOW, summed from the stored episode positions.
    ///
    /// **This is an ESTIMATE, and every surface that shows it has to say so.**
    /// A position says how far into an episode someone got, not how often they
    /// listened: hearing an episode three times counts once, and an episode
    /// deleted from the feed is missing entirely. It is nevertheless the honest
    /// choice here, because it works RETROACTIVELY. The alternative would be a
    /// new per-episode measurement that costs 85 % of the shared iCloud budget
    /// and would still know nothing about the past.
    /// `excluding` names episodes whose position was imported from another
    /// app and never listened to here: they are a state, not listening
    /// time, and would otherwise turn an import into hundreds of hours.
    static func shows(in defaults: [String: Any],
                      showId: (String) -> String?,
                      excluding imported: Set<String> = []) -> [String: Double] {
        shows(positions: ListeningStore.positions(inDictionary: defaults), showId: showId, excluding: imported)
    }

    /// The same over the position entries by item id, as the store holds them.
    static func shows(positions: [String: [Double]],
                      showId: (String) -> String?,
                      excluding imported: Set<String> = []) -> [String: Double] {
        var out: [String: Double] = [:]
        for (episodeId, stored) in positions {
            guard ItemNamespace.isPodcastEpisode(episodeId), stored.count >= 2 else { continue }
            guard !imported.contains(episodeId), let show = showId(episodeId) else { continue }
            // Only a finite position from 0 up counts: NaN and infinity
            // would turn the whole show's sum into one.
            guard stored[0].isFinite else { continue }
            out[show, default: 0] += max(stored[0], 0)
        }
        return out
    }

    /// Seconds per podcast SHOW from the MEASURED seconds per title, the
    /// counter Total sums by day. The statistics ask this one: shows from
    /// stored positions counted progress from the server, from other apps'
    /// devices and from before the counting, and summed above Total.
    static func shows(seconds: [String: Int], showId: (String) -> String?) -> [String: Double] {
        var out: [String: Double] = [:]
        for (episodeId, measured) in seconds where measured > 0 && ItemNamespace.isPodcastEpisode(episodeId) {
            guard let show = showId(episodeId) else { continue }
            out[show, default: 0] += Double(measured)
        }
        return out
    }

    /// The episodes of each show among the given titles, grouped once:
    /// the statistics name a show from one of its heard episodes.
    static func episodesByShow(_ ids: some Sequence<String>, showId: (String) -> String?) -> [String: [String]] {
        var out: [String: [String]] = [:]
        for id in ids where ItemNamespace.isPodcastEpisode(id) {
            guard let show = showId(id) else { continue }
            out[show, default: []].append(id)
        }
        return out
    }

    /// The top entries that have a name, longest first. An entry nobody can
    /// name is no row and takes no place: one "Unknown Show" summed what
    /// nobody could tell apart.
    static func namedTop(_ seconds: [String: Double], limit: Int, atLeast: Double = 0,
                         title: (String) -> String?) -> [(id: String, title: String, seconds: Double)] {
        var rows: [(id: String, title: String, seconds: Double)] = []
        for entry in top(seconds, limit: seconds.count, atLeast: atLeast) where rows.count < limit {
            guard let name = title(entry.id), !name.isEmpty else { continue }
            rows.append((id: entry.id, title: name, seconds: entry.seconds))
        }
        return rows
    }

    /// The rows of the statistics' shows from the measured seconds per
    /// title. `title` names a show, given its id and its heard episodes.
    /// `row` says under which row a show stands (`ServerShowRow`), nil for none.
    static func topShows(seconds: [String: Int], limit: Int, atLeast: Double, row: (_ showId: String) -> String? = { $0 },
                         title: (_ showId: String, _ episodes: [String]) -> String?) -> [(id: String, title: String, seconds: Double)] {
        let showId = { (episode: String) in AppStorageKeys.podcastShowId(forEpisodeId: episode).flatMap(row) }
        let measured = shows(seconds: seconds, showId: showId)
        let episodes = episodesByShow(seconds.keys, showId: showId)
        return namedTop(measured, limit: limit, atLeast: atLeast) { title($0, episodes[$0] ?? []) }
    }

    /// What stands below those rows: where every title's seconds travel the
    /// line names no device, else only this device's titles count.
    static func showsFooter(itemsTravel: Bool) -> String {
        itemsTravel
            ? String(localized: "Measured while you listen in Mär, from when it began counting.")
            : String(localized: "Measured while you listen in Mär on this device, from when it began counting.")
    }

    static func stationsFooter(stationsTravel: Bool) -> String { String(localized: "Measured while playing, on all your devices.") }

    /// Top entries of a per-key second count, longest first. Ties resolve by
    /// key so two devices rank the same list identically. `atLeast` keeps
    /// out what was barely heard, before the limit, so it takes no place.
    static func top(_ seconds: [String: Double], limit: Int,
                    atLeast: Double = 0) -> [(id: String, seconds: Double)] {
        RankedKeys.ranked(seconds.filter { $0.value > 0 && $0.value >= atLeast })
            .prefix(limit)
            .map { (id: $0.key, seconds: $0.value) }
    }
}
