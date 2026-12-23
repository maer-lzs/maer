// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A title no source on this device can name is said in words, never as a
/// made-up status code; an open nobody asked for says nothing to the person;
/// and the episode the takeover ladder found stays in the stock it was
/// found for.
@MainActor
struct ItemNotHereTests {
    final class Fetches { var count = 0 }

    @Test("every case has a sentence, none names domain, type or code")
    func eachCaseHasASentence() {
        for failure in [ItemNotHere.episodeNotLoadedHere, .episodeNotOnServer, .fileGone] {
            let sentence = failure.errorDescription ?? ""
            #expect(!sentence.isEmpty, "\(failure) has no sentence")
            #expect(failure.localizedDescription == sentence, "the system's text is the sentence")
            for word in ["404", "400", "Provider", "ItemNotHere", "error"] {
                #expect(!sentence.contains(word), "\(failure) says \(word)")
            }
        }
    }

    @Test("only a gesture reports a failure, mirror and restore never")
    func onlyAGestureSaysAFailure() {
        #expect(PlayerCoordinator.OpenOrigin.gesture.saysFailure)
        #expect(!PlayerCoordinator.OpenOrigin.mirror.saysFailure)
        #expect(!PlayerCoordinator.OpenOrigin.restore.saysFailure)
    }

    static func show(_ url: URL, episodes: Range<Int>) -> PodcastShow {
        PodcastShow(id: PodcastIdentity.feedKey(url.absoluteString), title: "Held",
                    author: nil, artworkURL: nil, description: nil,
                    feedURL: url.absoluteString,
                    episodes: episodes.map {
                        PodcastEpisode(guid: "rss:held:\(url.lastPathComponent)-\($0)", title: "Ep \($0)",
                                       audioURL: "https://held.example/\($0).mp3",
                                       pubDate: Double($0 + 1), duration: 60)
                    })
    }

    @Test("what the ladder found in the feed is afterwards in the stock and opens without a second fetch")
    func whatTheLadderFoundStaysInTheStock() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("item-not-here-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "item-not-here-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let subs = PodcastSubscriptions(
            fileURL: folder.appendingPathComponent("podcast_subscriptions.json"),
            database: MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path),
            defaults: defaults, isTheApp: false)
        await subs.ensureLoaded()
        let feed = try #require(URL(string: "https://held.example/\(UUID().uuidString.prefix(8))/feed.xml"))
        // The stock holds the two newest; the other device plays an older one.
        subs._testFeedFetcher = { url in .show(Self.show(url, episodes: 2..<4)) }
        try #require(await subs.subscribe(urlString: feed.absoluteString, notesCloud: false))
        let show = try #require(subs.shows.first)
        let wanted = "rss:held:\(feed.lastPathComponent)-0"
        try #require(subs.episode(guid: wanted) == nil, "the stock must lack the episode, or the case measures nothing")

        let fetches = Fetches()
        subs._testFeedFetcher = { url in
            await MainActor.run { fetches.count += 1 }
            return .show(Self.show(url, episodes: 0..<4))
        }
        let fresh = Self.show(feed, episodes: 0..<4)
        let added = await subs.absorb(fresh, showId: show.id)
        #expect(added == 2, "the two older episodes join the stock")
        #expect(subs.episode(guid: wanted)?.episode.title == "Ep 0", "the found episode is in the stock")
        #expect(subs.shows.first?.episodes.count == 4)
        #expect(fetches.count == 0, "absorbing asks the network nothing")
        #expect(await subs.absorb(fresh, showId: "feed:not-followed-here") == nil, "a show not followed here gains nothing")
        #expect(await subs.absorb(fresh, showId: show.id) == 0, "a second absorb adds nothing")
    }

    /// The person's own key and secret, and the directory's switch.
    private func directory(on: Bool) throws {
        AppStorageKeys.set("key", for: AppStorageKeys.podcastIndexKey)
        KeychainStore.save("secret", forKey: KeychainKey.podcastIndexSecret)
        AppStorageKeys.set(on, for: AppStorageKeys.podcastIndexSourceEnabled)
        try #require(AppStorageKeys.podcastIndexConfigured, "the precondition: a key and its secret are there")
    }

    /// With the directory off, though its key is there, and for a feed whose
    /// address carries access the button does not stand, and the load ends
    /// unasked: no count, the stock untouched.
    @Test("the button for the history stands where the load asks: not with the directory off, not for a feed that stays home", .ownStores,
          arguments: [(false, ""), (true, "?token=abc")])
    func anUnaskedHistoryIsNoFinding(on: Bool, access: String) async throws {
        try directory(on: on)
        let own = try OwnFolder()
        defer { own.remove() }
        let settings = try #require(OwnStores.current).defaults
        let subs = PodcastSubscriptions(fileURL: own.file("podcast_subscriptions.json"), database: own.database(),
                                        defaults: settings, isTheApp: false)
        await subs.ensureLoaded()
        let feed = try #require(URL(string: "https://held.example/\(UUID().uuidString.prefix(8))/feed.xml\(access)"))
        subs._testFeedFetcher = { url in .show(Self.show(url, episodes: 0..<2)) }
        try #require(await subs.subscribe(urlString: feed.absoluteString, notesCloud: false))
        let show = try #require(subs.shows.first)

        #expect(!PodcastSubscriptions.mayAskDirectory(for: show.feedURL), "a button stands whose tap asks nobody")
        #expect(await subs.loadFullHistory(showId: show.id) == nil, "not asked is no finding")
        #expect(await subs.loadFullHistory(showId: "feed:not-followed-here") == nil, "not followed here: not asked either")
        #expect(subs.shows.first?.episodes.count == 2, "the stock changed without an answer")
    }

    @Test("the button for the history stands for a public feed with the directory on, and goes with its switch", .ownStores)
    func theHistoryButtonAsksWhatTheLoadAsks() throws {
        let feed = "https://held.example/feed.xml"
        try directory(on: true)
        #expect(PodcastSubscriptions.mayAskDirectory(for: feed), "the button is gone where the load would ask")
        try directory(on: false)
        #expect(!PodcastSubscriptions.mayAskDirectory(for: feed), "a key alone is not permission to ask")
    }

    /// A followed show with its two newest episodes, in a stock of its own.
    private func followed(_ own: OwnFolder, _ settings: OwnDefaults, feed: URL) async throws -> PodcastSubscriptions {
        let subs = PodcastSubscriptions(fileURL: own.file("podcast_subscriptions.json"), database: own.database(),
                                        defaults: settings.defaults, isTheApp: false)
        await subs.ensureLoaded()
        subs._testFeedFetcher = { url in .show(Self.show(url, episodes: 2..<4)) }
        try #require(await subs.subscribe(urlString: feed.absoluteString, notesCloud: false))
        return subs
    }

    @Test("the episode a fetch of the feed names is handed out and filed in the stock; a feed that does not name it files nothing")
    func theLadderFilesWhatItFound() async throws {
        let own = try OwnFolder()
        let settings = OwnDefaults()
        defer { own.remove(); settings.remove() }
        let feed = try #require(URL(string: "https://held.example/\(UUID().uuidString.prefix(8))/feed.xml"))
        let subs = try await followed(own, settings, feed: feed)
        let show = try #require(subs.shows.first)
        let whole = Self.show(feed, episodes: 0..<4)
        let wanted = "rss:held:\(feed.lastPathComponent)-0"
        let missing = await PlayerCoordinator.fetchedEpisode("rss:held:none", showId: show.id, from: feed, into: subs) { _ in whole }
        #expect(missing == nil && subs.episode(guid: wanted) == nil, "a feed without the episode went into the stock")
        let found = await PlayerCoordinator.fetchedEpisode(wanted, showId: show.id, from: feed, into: subs) { _ in whole }
        #expect(found?.id == wanted)
        #expect(subs.episode(guid: wanted)?.episode.title == "Ep 0", "the open that follows asks the network a second time")
    }

    /// Through the real open, on both ways a title fails to open: the source
    /// answers with an error, or the device is offline without the title.
    @Test("a failed open is said after a gesture, never for the mirror or the restore",
          arguments: [.gesture, .mirror, .restore] as [PlayerCoordinator.OpenOrigin], [true, false])
    func theCoordinatorSpeaksThroughOneExit(origin: PlayerCoordinator.OpenOrigin, online: Bool) async {
        let source = MockProvider()
        let coordinator = CoordinatorRig.make(provider: source)
        coordinator.route = { _ in source }
        let item = LibraryItem(id: "not-here-\(UUID().uuidString)", media: nil, addedAt: nil)
        await Reachability.$assumed.withValue(online) { await coordinator.open(item: item, origin: origin) }
        #expect(source.asked.contains("detail \(item.id)") == online,
                "the precondition: online the open reaches the source, offline it ends before it")
        #expect(coordinator.viewModel == nil, "the precondition: the open failed")
        #expect((coordinator.loadError != nil) == (origin == .gesture), "\(origin): \(coordinator.loadError ?? "silent")")
    }
}
#endif
