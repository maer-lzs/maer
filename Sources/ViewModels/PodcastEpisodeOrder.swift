// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The order of a show's episodes, the one the show's page shows and the
/// car's list of the show asks: by date in the stored direction, the parts
/// of one work as a block. The shared rows asked the page, a view, for it
/// and read the stored sort always in the followed mode.
@MainActor
enum PodcastEpisodeOrder {
    nonisolated static func ordered(_ show: PodcastShow, newestFirst: Bool) -> [LibraryItem] {
        let items = show.episodes.map { podcastLibraryItem(show: show, episode: $0) }
        let chronological = items.sorted { a, b in
            let da = a.addedAt ?? 0, db = b.addedAt ?? 0
            return newestFirst ? da > db : da < db
        }
        // Container feeds (the radio-play pools) interleave many works. The
        // parts of one work become a contiguous block, ascending inside,
        // positioned where the block's first part already stood. Below the
        // density threshold nothing moves at all.
        return PodcastWorkOrder.ordered(chronological) { $0.title }
    }

    /// The episode of the button „Newest episode“: the newest by its date,
    /// also where the page groups the parts of a work; none once it is
    /// heard, and none in a show without episodes.
    nonisolated static func newestToHear(_ show: PodcastShow, isPlayed: (LibraryItem) -> Bool) -> LibraryItem? {
        let newest = show.episodes.map { podcastLibraryItem(show: show, episode: $0) }
            .max { ($0.addedAt ?? 0) < ($1.addedAt ?? 0) }
        return newest.flatMap { isPlayed($0) ? nil : $0 }
    }

    /// The mode a show's stored sort is read in, as its page reads it: a
    /// show on Audiobookshelf or followed here is a followed show, any
    /// other one is browsed.
    static func mode(of show: PodcastShow) -> PodcastShowMode {
        if ItemNamespace.isABSPodcast(show.id) { return .subscribed }
        return PodcastSubscriptions.shared.shows.contains { $0.id == show.id } ? .subscribed : .browsed
    }
}
