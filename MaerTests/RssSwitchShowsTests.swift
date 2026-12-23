// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// RSS switched off shows its shows nowhere: not in the library, not on
/// Start, not in the car or in Spotlight. The subscriptions stay.
struct RssSwitchShowsTests {
    static func show(_ name: String) -> PodcastShow {
        let feedURL = "https://\(name).example.com/feed.xml"
        return PodcastShow(id: "feed:\(PodcastIdentity.feedKey(feedURL))", title: name, author: nil, artworkURL: nil,
                           description: nil, feedURL: feedURL, episodes: [])
    }

    @Test("with RSS off its side gives no show; on, every show as before")
    func theSwitchGatesTheRssSide() {
        let shows = [Self.show("eins"), Self.show("zwei")]
        #expect(PodcastShowSources.rssSide(shows, active: false).isEmpty, "RSS is off and its shows still show")
        #expect(PodcastShowSources.rssSide(shows, active: true).map(\.id) == shows.map(\.id))
    }

    /// Audiobookshelf is off, so its side adds nothing from the session.
    @Test("the list of active shows follows the RSS switch, the subscription stays", .ownStores)
    @MainActor
    func theActiveShowsAskTheSwitch() async throws {
        AppStorageKeys.set(false, for: AppStorageKeys.absPodcastsEnabled)
        try await OwnPodcastStore.run { subs in
            let feed = "https://switch.example.com/feed.xml"
            subs._testFeedFetcher = { _ in .show(OwnPodcastStore.show(feed)) }
            let subscribed = await subs.subscribe(urlString: feed, notesCloud: false)
            try #require(subscribed)
            #expect(PodcastShowSources.active().map(\.feedURL) == [feed])
            #expect(PodcastShowSources.hasAny())
            AppStorageKeys.set(false, for: AppStorageKeys.rssEnabled)
            #expect(PodcastShowSources.active().isEmpty, "RSS is off and its show still shows")
            #expect(!PodcastShowSources.hasAny())
            #expect(subs.shows.count == 1, "the subscription went with the switch")
        }
    }
}
#endif
