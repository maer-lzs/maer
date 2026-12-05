// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Two private shows whose addresses differ only in the value of a secret
/// read as one masked identity, and the start folded the one with fewer
/// episodes into the other without looking at title or episodes, and
/// reported it as unsubscribed. Only twins of one show collapse.
struct PrivateTwinTests {
    static func show(_ token: String, title: String, prefix: String, episodes: Int) -> PodcastShow {
        let url = "https://premium-feed.zeit.de/sgh/rss-podcatcher?freebie=\(token)"
        let key = PodcastIdentity.feedKey(url)
        return PodcastShow(id: "feed:\(key)", title: title, author: nil, artworkURL: nil, description: nil,
                           feedURL: url,
                           episodes: (0..<episodes).map { i in
                               PodcastEpisode(guid: "rss:\(key):\(prefix)\(i)", title: "E\(i)",
                                              audioURL: "https://cdn.example/\(prefix)\(i).mp3",
                                              pubDate: Double(1000 + i), duration: 60)
                           })
    }

    @Test("two different shows behind one masked address both stay, nothing is retired")
    func twoShowsBothStay() {
        let one = Self.show("AAA", title: "Show One", prefix: "one-", episodes: 3)
        let two = Self.show("BBB", title: "Show Two", prefix: "two-", episodes: 8)
        var retired: [String] = []
        let (shows, _) = PodcastIdentity.migrate([one, two], moveProgress: { _, _ in },
                                                 retired: { loser, _ in retired.append(loser) })
        #expect(shows.count == 2, "two shows were folded into one")
        #expect(retired.isEmpty)
    }

    @Test("the rule: one show by its title or by a shared episode, else two")
    func theRule() {
        let a = Self.show("AAA", title: "Servus", prefix: "ep", episodes: 3)
        let renamed = Self.show("BBB", title: "Servus (new)", prefix: "ep", episodes: 5)
        let sameTitle = Self.show("CCC", title: " servus ", prefix: "x", episodes: 0)
        let other = Self.show("DDD", title: "Other", prefix: "y", episodes: 2)
        #expect(PodcastIdentity.sameShow(a, renamed), "a shared episode")
        #expect(PodcastIdentity.sameShow(a, sameTitle), "the same title")
        #expect(!PodcastIdentity.sameShow(a, other))
    }
}
#endif
