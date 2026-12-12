// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// PodcastShow + episode → LibraryItem (source-agnostic). The namespace in the
/// `guid`/`id` (`rss:`/`abspod:`) routes playback/cover/progress to the right
/// source. `nonisolated`: pure mapping, used from the off-main podcast-sections
/// compute.
///
/// The ONE mapping from an episode to an entry. Both providers kept a private
/// copy of it, field for field the same; it lives below the views so a
/// provider can ask it without reaching up into them.
nonisolated func podcastLibraryItem(show: PodcastShow, episode: PodcastEpisode) -> LibraryItem {
    LibraryItem(
        id: episode.guid,
        media: LibraryItemMedia(
            metadata: LibraryItemMetadata(
                title: episode.title, authorName: show.title, narratorName: nil,
                seriesName: show.title, genres: nil, publishedYear: nil,
                description: episode.description
            ),
            duration: episode.duration, chapters: nil,
            tracks: [ABSAudioTrack(index: 0, startOffset: nil, duration: episode.duration,
                                   contentUrl: episode.audioURL, metadata: nil)]
        ),
        addedAt: episode.pubDate
    )
}

nonisolated extension PodcastEpisode {
    /// An episode of a library server's show that only its feed carries,
    /// as a playable feed episode: it streams from the original host and
    /// carries the `rss:<feedKey>:<guid>` id, so its progress is the one of
    /// the same episode from the feed itself.
    static func fromServerFeed(feedURL: String, id: String, title: String, enclosureURL: String,
                               publishedAt: Double, duration: Double) -> PodcastEpisode {
        PodcastEpisode(guid: SharedLink.episodeId(feedURL: feedURL, guid: id), title: title,
                       audioURL: enclosureURL, pubDate: publishedAt, duration: duration)
    }
}
