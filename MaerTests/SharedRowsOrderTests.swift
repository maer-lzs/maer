// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The car's list of a show asked the order of the show's page, a view,
/// from the shared rows, and read the stored sort always as that of a
/// followed show: a show listened along without following it came in the
/// order of the followed mode, not its own.
struct SharedRowsOrderTests {
    private func show(_ id: String) -> PodcastShow {
        PodcastShow(id: id, title: "Show", author: nil, artworkURL: nil, description: nil, feedURL: "https://feeds.example/\(id)",
                    episodes: (1...3).map { PodcastEpisode(guid: "\(id):\($0)", title: ["Apple", "Birch", "Cedar"][$0 - 1],
                                                           audioURL: "https://feeds.example/\($0).mp3", pubDate: Double($0) * 86_400_000, duration: 600) })
    }

    /// The stored order says oldest first for both shows. The one on
    /// Audiobookshelf counts as followed and keeps it; the one only listened
    /// along to starts from the default, as its page does.
    @Test("the car's list stands in the order of the show's page: the stored one of a followed show, the default of a browsed one")
    @MainActor
    func theRowsAskTheModels() {
        let own = OwnDefaults()
        defer { own.remove() }
        let followed = show("abspod:order-\(UUID().uuidString)"), browsed = show("feed:order-\(UUID().uuidString)")
        for show in [followed, browsed] {
            own.defaults.set(false, forKey: PodcastShowPreferences.sortKey(showId: show.id))
            #expect(PodcastEpisodeOrder.mode(of: show) == (show.id == followed.id ? .subscribed : .browsed), "the precondition")
        }
        #expect(SharedRows.showEpisodes(followed, defaults: own.defaults).map(\.id) == ["\(followed.id):1", "\(followed.id):2", "\(followed.id):3"])
        #expect(SharedRows.showEpisodes(browsed, defaults: own.defaults).map(\.id) == ["\(browsed.id):3", "\(browsed.id):2", "\(browsed.id):1"],
                "a show only listened along to came in the order of a followed one")
    }
}
#endif
