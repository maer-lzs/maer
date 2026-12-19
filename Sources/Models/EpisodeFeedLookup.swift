// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The feed address of an episode, by its id, from the three places that
/// know it: the subscriptions, the browsed shows of this session, and the
/// episodes heard of a show nobody follows. Asked once per stand by Start's
/// Continue row, so the subscriptions answer from a table instead of a
/// search over every episode of every show (measured on a device: 846 ms
/// per switch to Start, most of it in that search). Pure, so the order of
/// the three places has a witness.
nonisolated struct EpisodeFeedLookup {
    /// Episode id to feed address over the subscriptions.
    let subscribed: [String: String]
    /// The browsed half of this session.
    let session: (String) -> String?
    /// The heard half, kept in the settings.
    let listened: (String) -> String?

    /// The subscriptions first, then the browsed half, then the heard one.
    func feed(of episodeId: String) -> String? {
        subscribed[episodeId] ?? session(episodeId) ?? listened(episodeId)
    }

    /// The table of the subscriptions. An episode that stands in two shows
    /// gives the feed of the FIRST of them, as the search it replaces did
    /// (`shows.first { … }`); the episode index of the store keeps the
    /// last, so this is a table of its own.
    static func index(_ shows: [PodcastShow]) -> [String: String] {
        var table: [String: String] = [:]
        for show in shows {
            for episode in show.episodes where table[episode.guid] == nil { table[episode.guid] = show.feedURL }
        }
        return table
    }
}
