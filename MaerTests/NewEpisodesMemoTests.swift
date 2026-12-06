// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The row of new episodes was built anew on every call: Home and the car
/// ask it again and again while nothing changed. The same shows give the
/// row remembered; a new episode builds it again.
@MainActor
@Suite(.serialized)
struct NewEpisodesMemoTests {
    private func show(_ id: String, episodes: Int) -> PodcastShow {
        PodcastShow(id: "rss:\(id)", title: id, author: nil, artworkURL: nil, description: nil, feedURL: "https://\(id).example/feed",
                    episodes: (0..<episodes).map {
                        PodcastEpisode(guid: "rss:\(id):\($0)", title: "\($0)", audioURL: "", pubDate: Double($0 + 1) * 1000, duration: 60)
                    })
    }

    @Test("the same shows give the remembered row, a new episode builds it again")
    func theRowIsRemembered() {
        let tag = UUID().uuidString.prefix(6)
        let shows = [show("a\(tag)", episodes: 3), show("b\(tag)", episodes: 2)]
        let before = SharedRows.newEpisodeBuilds
        let first = SharedRows.newEpisodeIds(shows: shows, limit: 10)
        let again = SharedRows.newEpisodeIds(shows: shows, limit: 10)
        #expect(again == first)
        #expect(SharedRows.newEpisodeBuilds - before == 1, "the same shows built the row again")
        let grown = [show("a\(tag)", episodes: 4), show("b\(tag)", episodes: 2)]
        _ = SharedRows.newEpisodeIds(shows: grown, limit: 10)
        #expect(SharedRows.newEpisodeBuilds - before == 2, "a new episode did not build the row again")
    }
}
#endif
