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

    @Test("the list of active shows asks the RSS switch, as it asks the Audiobookshelf switch", .needsTheSources)
    func theActiveShowsAskTheSwitch() throws {
        let text = try FetchAnswerTests.squeezedSource("Sources/ViewModels/PodcastShowSources.swift")
        #expect(text.contains("PodcastShowMerge.merge(abs: absShows(), rss: rssShows())"),
                "the active shows take the RSS side without its switch")
        #expect(text.contains("rssSide(PodcastSubscriptions.shared.shows, active: AppStorageKeys.rssActive)"),
                "the RSS side of the session asks its switch")
    }
}
#endif
