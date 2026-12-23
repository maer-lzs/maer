// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Combine
@testable import Maer

/// How often the subscription store publishes. Every publish re-runs every
/// view that observes it, so whether an observation belongs in a leaf
/// depends on this number: a store that publishes per show and per refresh
/// is expensive to observe in a container, one that publishes once per event
/// is not.
///
/// The store under measurement is its OWN instance, on a folder, a database
/// and a defaults suite of its own, and not connected to the app: the
/// witness runs the same on an erased simulator and leaves nothing in the
/// app's stock.
struct PodcastPublishCountTests {
    @MainActor
    final class Tally {
        var count = 0
        var episodes: [String: Int] = [:]
    }

    static func fixture(_ url: URL, episodes: Int) -> PodcastShow {
        PodcastShow(id: PodcastIdentity.feedKey(url.absoluteString), title: "Count",
                    author: nil, artworkURL: nil, description: nil,
                    feedURL: url.absoluteString,
                    episodes: (0..<episodes).map {
                        PodcastEpisode(guid: "rss:count:\(url.lastPathComponent)-\($0)", title: "Ep \($0)",
                                       audioURL: "https://count.example/\($0).mp3",
                                       pubDate: Double($0 + 1), duration: 60)
                    })
    }

    /// The refresh is gated by the RSS source switches, which live in the
    /// app's settings. The witness sets them and puts back exactly what was
    /// there, instead of assuming them.
    @MainActor
    static func openTheRSSGate() -> @MainActor () -> Void {
        let keys = [AppStorageKeys.podcastsTabEnabled, AppStorageKeys.rssEnabled]
        let was = keys.map { UserDefaults.standard.object(forKey: $0) }
        for key in keys { UserDefaults.standard.set(true, forKey: key) }
        return {
            for (key, value) in zip(keys, was) {
                if let value { UserDefaults.standard.set(value, forKey: key) }
                else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
    }

    /// The seat became replaceable; the app's store must still take exactly
    /// the app's values, or every subscription would move to a place the app
    /// never reads.
    @Test("the subscription store of the app takes the values of the app")
    @MainActor
    func theAppStoreTakesTheAppsValues() {
        let app = PodcastSubscriptions.shared
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #expect(app._testFileURL == documents.appendingPathComponent("podcast_subscriptions.json"))
        #expect(app._testDatabase === MaerDatabase.shared)
        #expect(app._testDefaults === UserDefaults.standard)
        #expect(app.isTheApp)
    }

    @Test("How often the subscription store reports: per refresh, per subscription, per unsubscribe", .ownStores)
    @MainActor
    func howOftenTheSubscriptionStorePublishes() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        try OwnPodcastStore.openRSS()

        let subs = PodcastSubscriptions(fileURL: folder.file("podcast_subscriptions.json"), database: folder.database(),
                                        defaults: AppStorageKeys.store, isTheApp: false)
        await subs.ensureLoaded()
        let tally = Tally()
        let run = UUID().uuidString.prefix(8)
        subs._testFeedFetcher = { url in
            guard url.host == "count.example" else { return .status(404) }
            let episodes = await MainActor.run { tally.episodes[url.absoluteString] ?? 1 }
            return .show(Self.fixture(url, episodes: episodes))
        }
        let listener = subs.objectWillChange.sink { _ in
            MainActor.assumeIsolated { tally.count += 1 }
        }
        defer { listener.cancel() }

        var refreshes: [Int: Int] = [:]
        var subscribes: [Int] = []
        var unsubscribes: [Int] = []
        var guids: [String] = []
        for size in [1, 5, 20] {
            var feeds: [String] = []
            for index in 0..<size {
                let feed = "https://count.example/\(run)-\(size)-\(index)/feed.xml"
                tally.count = 0
                let added = await subs.subscribe(urlString: feed, notesCloud: false)
                try #require(added, "das Abo \(feed) kam nicht zustande")
                subscribes.append(tally.count)
                feeds.append(feed)
            }
            #expect(subs.shows.count == size, "die eigene Instanz traegt genau ihre Test-Feeds")
            // Each feed now carries one new episode, as a refresh would find.
            for feed in feeds { tally.episodes[feed] = 2 }
            tally.count = 0
            await subs.refreshAll()
            refreshes[size] = tally.count
            #expect(feeds.allSatisfy { feed in
                subs.shows.first { $0.feedURL == feed }?.episodes.count == 2
            }, "das Auffrischen hat die neue Folge nicht uebernommen, der Fall misst nichts")
            guids += subs.shows.flatMap { $0.episodes.map(\.guid) }
            for feed in feeds {
                tally.count = 0
                subs.unsubscribe(id: PodcastIdentity.feedKey(feed), notesCloud: false)
                unsubscribes.append(tally.count)
            }
        }
        // Measured, then written down: one publish per refresh whatever the
        // number of shows, one per subscription, one per removal.
        #expect(refreshes == [1: 1, 5: 1, 20: 1], "ein Auffrischen meldet einmal, nicht je Sendung")
        #expect(subscribes.count == 26 && subscribes.allSatisfy { $0 == 1 })
        #expect(unsubscribes.count == 26 && unsubscribes.allSatisfy { $0 == 1 })

        // Each round ends empty, in memory and in the rows, and the healing
        // pass at the end of each refresh wrote no listening entry.
        await subs.awaitPendingWrites()
        let rows = await subs._testRowCounts()
        #expect(subs.shows.isEmpty && rows == PodcastRowStore.Counts(shows: 0, episodes: 0))
        #expect(guids.count == 52 && guids.allSatisfy { ListeningStore.backup($0) == nil },
                "the healing wrote a listening state for an episode nobody heard")
    }
}
#endif
