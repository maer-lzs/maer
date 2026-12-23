// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The explicit mark of podcasts: one rule, one letter, on episode rows, the
/// episode page and the show page.
struct PodcastExplicitTests {
    @Test("an episode carries the E by its own flag, without one by the flag of the show")
    func theEpisodeTagWinsElseTheShow() {
        #expect(PodcastExplicit.marks(episode: true, show: false))
        #expect(!PodcastExplicit.marks(episode: false, show: true), "a clean episode of an explicit show")
        #expect(PodcastExplicit.marks(episode: nil, show: true))
        #expect(!PodcastExplicit.marks(episode: nil, show: nil))
        #expect(PodcastExplicit.marks(show: true) && !PodcastExplicit.marks(show: nil))
    }

    /// The row's facts come from the store its list observes, any store:
    /// a kept episode without an enclosure is text only, the show's tag
    /// marks a clean episode of it, and an episode no show holds plays.
    @Test("the facts of an episode row come from the store the list observes, from any of them")
    @MainActor
    func theRowsFactsComeFromTheObservedStore() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("episode-facts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let suite = "episode-facts-\(UUID().uuidString)"
        let own = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let subs = PodcastSubscriptions(fileURL: folder.appendingPathComponent("podcast_subscriptions.json"),
                                        database: MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path),
                                        defaults: own, isTheApp: false)
        await subs.ensureLoaded()
        var spoken = PodcastEpisode(guid: "rss:facts:1", title: "Gesprochen", audioURL: "https://feeds.example/1.mp3",
                                    pubDate: 1, duration: 600)
        spoken.explicit = false
        let textOnly = PodcastEpisode(guid: "rss:facts:2", title: "Nur Text", audioURL: "", pubDate: 2, duration: 0)
        var show = PodcastShow(id: "feed:facts", title: "Fakten", author: nil, artworkURL: nil, description: nil,
                               feedURL: "https://feeds.example/facts.xml", episodes: [spoken, textOnly])
        show.explicit = true
        subs._seedForUITest([show])
        #expect(PodcastEpisodeFacts.of("rss:facts:1", in: subs) == PodcastEpisodeFacts(isPlayable: true, marksExplicit: false),
                "the episode's own tag wins over the show's")
        #expect(PodcastEpisodeFacts.of("rss:facts:2", in: subs) == PodcastEpisodeFacts(isPlayable: false, marksExplicit: true),
                "text only, marked by the show")
        #expect(PodcastEpisodeFacts.of("rss:facts:9", in: subs) == PodcastEpisodeFacts(), "an episode no show holds plays")
        #expect(PodcastEpisodeFacts.of("abspod:x:1", in: subs) == PodcastEpisodeFacts())
        #expect(PodcastSubscriptions.isPlayableEpisode(itemId: "abspod:x:1", episode: textOnly),
                "only a kept feed episode can be text only")
        #expect(!PodcastSubscriptions.isPlayableEpisode(itemId: "rss:facts:2", episode: textOnly))
        #expect(PodcastSubscriptions.isPlayableEpisode(itemId: "rss:facts:2", episode: nil))
    }
}
#endif
