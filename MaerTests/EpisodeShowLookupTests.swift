// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The show of an Audiobookshelf episode was found by searching every
/// episode of every show, for each episode a search asked about. The id of
/// the episode names its show; the show is read from it.
struct EpisodeShowLookupTests {
    private func show(_ id: String, episodes: [String]) -> PodcastShow {
        PodcastShow(id: "abspod:\(id)", title: id, author: nil, artworkURL: nil, description: nil, feedURL: "",
                    episodes: episodes.map {
                        PodcastEpisode(guid: "abspod:\(id):\($0)", title: $0, audioURL: "", pubDate: 0, duration: 0)
                    })
    }

    @Test("the show is the one the id names, not one whose id only starts the same")
    func theIdNamesTheShow() {
        let shows = [show("ab", episodes: ["1"]), show("a", episodes: ["1", "2"])]
        let found = PodcastShowSources.show(forEpisodeId: "abspod:a:2", subscribed: { _ in nil }, absShows: shows)
        #expect(found?.id == "abspod:a")
        #expect(PodcastShowSources.show(forEpisodeId: "abspod:ab:1", subscribed: { _ in nil }, absShows: shows)?.id == "abspod:ab")
    }

    @Test("the show is found by the id alone, also for an episode its list does not hold; an unknown show is none")
    func theIdIsReadFirst() {
        let shows = [show("b", episodes: ["1"]), show("a", episodes: [])]
        let found = PodcastShowSources.show(forEpisodeId: "abspod:a:9", subscribed: { _ in nil }, absShows: shows)
        #expect(found?.id == "abspod:a", "the episodes were searched instead of the id read")
        #expect(PodcastShowSources.show(forEpisodeId: "abspod:c:1", subscribed: { _ in nil }, absShows: shows) == nil)
    }
}
#endif
