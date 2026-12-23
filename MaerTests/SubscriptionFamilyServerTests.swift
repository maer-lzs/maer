// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The family (iCloud or the service) and the podcast server say the same
/// thing. Two devices in one family, one of them with a gpodder server
/// standing in as a list in memory: what gpodder holds reaches the device
/// without a server, what that device changes reaches gpodder, a pull after
/// an unsubscribe brings nothing back, and the stands of the feed stay.
/// The device with the server is the shared subscription store; the device
/// without one is a dictionary.
@MainActor
struct SubscriptionFamilyServerTests {
    final class FakeGPodder: GPodderSubscriptionTransport {
        var server: Set<String>
        var uploads: [(add: [String], remove: [String])] = []
        /// The next upload fails on the line, before the server took it.
        var failNextUpload = false
        init(_ server: Set<String>) { self.server = server }
        func subscriptions() async throws -> [String] { Array(server) }
        func uploadSubscriptions(add: [String], remove: [String]) async throws {
            if failNextUpload {
                failNextUpload = false
                throw URLError(.networkConnectionLost)
            }
            uploads.append((add, remove))
            server.formUnion(add)
            server.subtract(remove)
        }
    }

    private static let mergeKeys = [AppStorageKeys.gpodderLastSyncedFeeds, AppStorageKeys.gpodderPendingRemoveLocal,
                                    AppStorageKeys.gpodderPendingRemoveServer, AppStorageKeys.gpodderUserRemovedFeeds,
                                    AppStorageKeys.gpodderUnsubscribesSpent]

    private func show(_ feedURL: String, guid: String) -> PodcastShow {
        PodcastShow(id: "rss:\(PodcastIdentity.feedKey(feedURL))", title: "Show \(guid)", author: "Host",
                    artworkURL: nil, description: nil, feedURL: feedURL,
                    episodes: [PodcastEpisode(guid: guid, title: "Ep", audioURL: "https://x.example/\(guid).mp3",
                                              pubDate: 1_700_000_000_000, duration: 1800,
                                              description: nil, imageURL: nil, chaptersURL: nil)])
    }

    /// The shared store, loaded and with every feed answered by `show`, and
    /// the merge as before a first round: a state of before would read the
    /// feeds of other witnesses as removed. The rounds and the shared store
    /// keep it in the app's settings, so it is put back there; the shows
    /// under `base` go again.
    private func fromAFirstRound(_ base: String, show: @escaping (URL) -> PodcastShow,
                                 _ body: (PodcastSubscriptions) async throws -> Void) async throws {
        let subs = PodcastSubscriptions.shared
        await subs.ensureLoaded()
        subs._testSetLoaded(true)
        try await Leftover.defaults([:], keeping: Self.mergeKeys) {
            for key in Self.mergeKeys { UserDefaults.standard.removeObject(forKey: key) }
            subs._testFeedFetcher = { .show(show($0)) }
            defer {
                subs._testFeedFetcher = nil
                for show in subs.shows where show.feedURL.hasPrefix(base) { subs.unsubscribe(id: show.id, notesCloud: false) }
            }
            try await body(subs)
        }
    }

    @Test("a failed upload confirms no removal: the retry of the same round reads the pending removals of the run before, not its own; the next round applies them")
    func aFailedUploadConfirmsNoRemoval() async throws {
        let base = "https://example.org/pending-\(UUID().uuidString.prefix(8))"
        // Eight, so two dropped stay under the share that reads as
        // implausible and wait as pending instead.
        let feeds = (1...8).map { "\(base)/\($0).xml" }
        try await fromAFirstRound(base, show: { self.show($0.absoluteString, guid: "rss:\($0.absoluteString)") }) { subs in
            let gpodder = FakeGPodder(Set(feeds))
            let sync = GPodderSync.shared
            _ = try await sync.syncSubscriptions(gpodder)
            #expect(feeds.allSatisfy { feed in subs.shows.contains { $0.feedURL == feed } }, "the precondition: all eight followed")

            // The server drops two feeds (a removal that waits for a second
            // confirmation), and the person drops a third here, so the round
            // has something to upload; the upload fails.
            gpodder.server.subtract([feeds[2], feeds[3]])
            let first = try #require(subs.shows.first { $0.feedURL == feeds[0] })
            subs.unsubscribe(id: first.id)
            gpodder.failNextUpload = true
            await #expect(throws: (any Error).self) { _ = try await sync.syncSubscriptions(gpodder) }
            // The retry of the same round.
            _ = try await sync.syncSubscriptions(gpodder)
            #expect(subs.shows.contains { $0.feedURL == feeds[2] } && subs.shows.contains { $0.feedURL == feeds[3] },
                    "two feeds the server dropped stay until a second round confirms it; a failed upload is no round")
            _ = try await sync.syncSubscriptions(gpodder)
            #expect(!subs.shows.contains { $0.feedURL == feeds[2] || $0.feedURL == feeds[3] },
                    "the second round that ran did not confirm the removal")
        }
    }

    @Test("gpodder → iPhone → iPad; unsubscribe iPad → iPhone → gpodder, the pull does not bring it back; new subscription iPad → gpodder; listening stands stay")
    func theFamilyAndGpodderConverge() async throws {
        let run = UUID().uuidString.prefix(8)
        let base = "https://example.org/family-\(run)"
        let feed = "\(base)/feed.xml"
        let other = "\(base)/other.xml"
        let guid = "rss:family:\(run):ep-1"
        defer { ListeningStore.clearBackup(guid) }
        try await fromAFirstRound(base, show: { self.show($0.absoluteString, guid: $0.absoluteString == feed ? guid : "\(guid)-other") }) { subs in
            // The family: iPad without a server (a dictionary), iPhone with
            // one (the shared store).
            let cloud = UserChoiceFakeCloud()
            let padSettings = OwnDefaults(), phoneSettings = OwnDefaults()
            defer { padSettings.remove(); phoneSettings.remove() }
            var clock: Double = 1_000
            var padSubs: [String: String] = [:]
            let pad = UserChoiceCloudSync(defaults: padSettings.defaults, cloud: cloud, syncEnabled: { true },
                                          now: { clock += 1; return clock }, idFormSettled: { true })
            pad.localSubscriptions = { padSubs }
            pad.subscriptionAdopter = { added, removed in
                for entry in added { padSubs[PodcastIdentity.feedKey(entry.feedURL)] = entry.feedURL }
                for key in removed { padSubs[key] = nil }
            }
            let phone = UserChoiceCloudSync(defaults: phoneSettings.defaults, cloud: cloud, syncEnabled: { true },
                                            now: { clock += 1; return clock }, idFormSettled: { true })
            phone.localSubscriptions = { subs.subscriptionsForCloud() }
            // What the iPhone takes from the family runs in a task of its
            // own; each step waits for it.
            var adoption: Task<Void, Never>?
            phone.subscriptionAdopter = { added, removed in adoption = subs.adoptCloudSubscriptions(added: added, removed: removed) }
            let gpodder = FakeGPodder([feed])
            let sync = GPodderSync.shared

            // (a) gpodder → iPhone → iPad.
            _ = try await sync.syncSubscriptions(gpodder)
            #expect(subs.shows.contains { $0.feedURL == feed }, "the precondition: the pull followed the feed here")
            phone.reconcile()
            pad.reconcile()
            #expect(padSubs.values.contains(feed), "the server's feed reached the device without a server")

            // (d) a stand of the feed, before the unsubscribe.
            ListeningStore.store(guid, entry: [420, clock, 1800])
            let standBefore = ListeningStore.backup(guid)
            #expect(standBefore != nil)

            // (b) the iPad unsubscribes: iPhone applies, gpodder loses the
            // feed, and the pull after that brings nothing back.
            padSubs = [:]
            pad.noteSubscription(feedURL: feed, subscribed: false)
            phone.reconcile()
            // may be nil: nothing to take starts no adoption, and the checks on the shows follow
            await adoption?.value
            #expect(!subs.shows.contains { $0.feedURL == feed }, "the device with the server applied the family's unsubscribe")
            #expect(PodcastSubscriptions.userRemovedFeeds().contains(PodcastIdentity.normalizeFeedURL(feed)),
                    "the family's unsubscribe is the person's intent")
            _ = try await sync.syncSubscriptions(gpodder)
            #expect(!gpodder.server.contains(feed), "gpodder lost the feed")
            _ = try await sync.syncSubscriptions(gpodder)
            #expect(!subs.shows.contains { $0.feedURL == feed }, "the pull after the push brings it not back")
            #expect(!gpodder.server.contains(feed))
            #expect(ListeningStore.backup(guid) == standBefore, "the stand of the feed is untouched")

            // (c) a new subscription on the iPad reaches gpodder.
            padSubs[PodcastIdentity.feedKey(other)] = other
            pad.noteSubscription(feedURL: other, subscribed: true)
            phone.reconcile()
            // may be nil: nothing to take starts no adoption, and the checks on the shows follow
            await adoption?.value
            #expect(subs.shows.contains { $0.feedURL == other }, "the device with the server followed the family's new feed")
            _ = try await sync.syncSubscriptions(gpodder)
            #expect(gpodder.server.contains(other), "the new subscription reached gpodder")
        }
    }

    /// A feed with access in its address, subscribed here: the rounds neither
    /// send it nor, where the server holds it from before, take it away
    /// there or here; a plain feed goes as before.
    @Test("a feed that stays home is not sent to gpodder, and one the server already holds is removed on neither side")
    func aFeedThatStaysHomeIsLeftAlone() async throws {
        let subs = PodcastSubscriptions.shared
        await subs.ensureLoaded()
        subs._testSetLoaded(true)
        let run = UUID().uuidString.prefix(8)
        let base = "https://example.org/home-\(run)"
        let (new, held, plain) = ("\(base)/new.xml?access_token=a", "\(base)/held.xml?access_token=b", "\(base)/plain.xml")
        try await Leftover.defaults([AppStorageKeys.gpodderSyncsPremiumFeeds: false], keeping: Self.mergeKeys) {
            for key in Self.mergeKeys { UserDefaults.standard.removeObject(forKey: key) }
            // Synced before the rule: the server and the last state hold it.
            UserDefaults.standard.set([PodcastIdentity.normalizeFeedURL(held)], forKey: AppStorageKeys.gpodderLastSyncedFeeds)
            subs._testFeedFetcher = { url in .show(self.show(url.absoluteString, guid: "rss:home:\(run):\(url.lastPathComponent)")) }
            defer {
                subs._testFeedFetcher = nil
                for show in subs.shows where show.feedURL.hasPrefix(base) { subs.unsubscribe(id: show.id, notesCloud: false) }
            }
            for feed in [new, held, plain] { _ = await subs.subscribe(urlString: feed, notesCloud: false) }
            #expect([new, held, plain].allSatisfy { feed in subs.shows.contains { $0.feedURL == feed } }, "the precondition: all three followed")

            let gpodder = FakeGPodder([held])
            for round in 1...3 {
                _ = try await GPodderSync.shared.syncSubscriptions(gpodder)
                #expect(!gpodder.uploads.contains { $0.add.contains(new) }, "round \(round) sent an address that stays home")
                #expect(gpodder.server.contains(held), "round \(round) took the held feed off the server unasked")
                #expect(subs.shows.contains { $0.feedURL == held }, "round \(round) unsubscribed the held feed here")
            }
            #expect(gpodder.server.contains(plain), "a plain feed no longer goes")
        }
    }

    /// Left unnoted, a feed the server dropped came back through the family.
    @Test("what a gpodder round applies here is noted to the family: the feeds it follows and the one it leaves")
    func theRoundNotesItsLocalChangesToTheFamily() async throws {
        let base = "https://example.org/noted-\(UUID().uuidString.prefix(8))"
        let feed = "\(base)/feed.xml", stays = "\(base)/stays.xml"
        try await fromAFirstRound(base, show: { self.show($0.absoluteString, guid: "rss:\($0.absoluteString)") }) { subs in
            let told = subs.notesSubscription
            defer { subs.notesSubscription = told }
            var notes: [String] = []
            subs.notesSubscription = { address, follows in
                if address.hasPrefix(base) { notes.append("\(follows ? "follows" : "leaves") \(address)") }
            }
            let gpodder = FakeGPodder([feed, stays])
            _ = try await GPodderSync.shared.syncSubscriptions(gpodder)
            #expect(notes.sorted() == ["follows \(feed)", "follows \(stays)"], "what the round follows stays untold: \(notes)")
            notes = []
            // One feed the server drops goes here at once.
            gpodder.server.remove(feed)
            _ = try await GPodderSync.shared.syncSubscriptions(gpodder)
            #expect(!subs.shows.contains { $0.feedURL == feed }, "the precondition: the round left the feed")
            #expect(notes == ["leaves \(feed)"], "the drop stays untold: \(notes)")
        }
    }
}
#endif
