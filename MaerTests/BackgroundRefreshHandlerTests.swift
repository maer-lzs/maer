// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import UserNotifications
import Foundation
@testable import Maer

/// The BGTask launch handler runs on the scheduler queue (NOT the main
/// actor). The testable core must be callable from an arbitrary executor
/// without tripping isolation, hop its work to the main actor, and always
/// complete.
struct BackgroundRefreshHandlerTests {
    @Test("launchWork is safe off-main, runs on the main actor and completes")
    func offMainLaunch() async {
        let ranOnMain = LockedBox(false)
        let completed = LockedBox(false)

        // Simulate the scheduler queue: call from a detached (non-main) task.
        let work = await Task.detached {
            dispatchPrecondition(condition: .notOnQueue(.main))
            return PodcastRefreshService.launchWork(
                run: { @MainActor in
                    // Being ON the main actor here IS the assertion.
                    MainActor.assertIsolated()
                    ranOnMain.set(true)
                },
                complete: { success in completed.set(success) })
        }.value
        await work.value

        #expect(ranOnMain.get())
        #expect(completed.get())
    }

    @Test("a notification centre that never answers ends no run: its answer is unknown, neither allowed nor refused",
          .timeLimit(.minutes(1)))
    @MainActor
    func aSilentNotificationCentreHoldsNothing() async {
        let (never, held) = AsyncStream<Void>.makeStream()
        defer { held.finish() }
        let asked = await PodcastRefreshService.notificationStatus(budget: 0.05) {
            for await _ in never {}
            return .authorized
        }
        #expect(asked == nil)
        let refused = await PodcastRefreshService.notificationStatus(budget: 30) { .denied }
        #expect(refused == .denied)
        let message = NewEpisodeDigest.Message(title: "t", body: "b", target: .latestEpisodes)
        await PodcastRefreshService.handOver(message, budget: 0.05) { for await _ in never {} }
    }

    @Test("an expired (cancelled) work task still completes — BGTask contract")
    func cancelStillCompletes() async {
        let completed = LockedBox(false)
        let work = PodcastRefreshService.launchWork(
            run: { try? await Task.sleep(for: .seconds(5)) },
            complete: { _ in completed.set(true) })
        work.cancel()   // expiration handler semantics
        await work.value
        #expect(completed.get())
    }
}

/// Which episodes of a run are new: what the feed did not carry before,
/// whatever its date says.
struct NewEpisodeWatchTests {
    private func episode(_ guid: String, _ pubDate: Double) -> PodcastEpisode {
        PodcastEpisode(guid: guid, title: guid, audioURL: "https://feed.example/\(guid).mp3", pubDate: pubDate, duration: 60)
    }

    @Test("a new episode with an older date than the newest is announced; the first contact announces nothing")
    func anOlderDatedNewEpisodeIsNew() {
        let a = episode("a", 10), b = episode("b", 5), c = episode("c", 20)
        #expect(PodcastRefreshService.newEpisodes(in: [a, b], seen: nil).isEmpty, "the first contact is only the baseline")
        let seen = PodcastRefreshService.Seen(newest: 10, guids: ["a"])
        #expect(PodcastRefreshService.newEpisodes(in: [a, b], seen: seen).map(\.guid) == ["b"],
                "an episode the feed did not carry before, dated back, was never announced")
        #expect(PodcastRefreshService.newEpisodes(in: [a, b, c], seen: seen).map(\.guid).sorted() == ["b", "c"])
        #expect(PodcastRefreshService.newEpisodes(in: [a], seen: seen).isEmpty)
    }

    private func show(_ id: String, feed: String = "", _ episodes: [PodcastEpisode]) -> PodcastShow {
        PodcastShow(id: id, title: id, author: nil, artworkURL: nil, description: nil, feedURL: feed, episodes: episodes)
    }

    @MainActor
    @Test("shows without a feed address keep a baseline each: a second run with nothing new says nothing, and a new episode is said for its show alone")
    func showsWithoutAFeedKeepTheirOwnBaseline() {
        let one = show("abspod:one", [episode("one-1", 10)])
        let two = show("abspod:two", [episode("two-1", 20), episode("two-2", 30)])
        let first = PodcastRefreshService.look(at: [one, two], stored: [:], announces: { _ in true })
        #expect(first.news.isEmpty, "the first contact is only the baseline: \(first.news)")
        let second = PodcastRefreshService.look(at: [one, two], stored: first.stored, announces: { _ in true })
        #expect(second.news.isEmpty, "nothing is new, and it said \(second.news)")
        let grown = show("abspod:two", two.episodes + [episode("two-3", 25)])
        let third = PodcastRefreshService.look(at: [one, grown], stored: second.stored, announces: { _ in true })
        #expect(third.news.map(\.title) == ["abspod:two"] && third.news.first?.newCount == 1, "\(third.news)")
    }

    /// The state an earlier build left: one entry under the empty address,
    /// written by whichever show came last.
    @MainActor
    @Test("the first run after the update announces nothing old for a show without a feed address, and a show with one goes on")
    func theFirstRunAfterTheUpdateIsQuiet() {
        let feed = "https://feed.example/a"
        let stored: [String: Any] = ["": ["newest": 30.0, "guids": ["two-1", "two-2"]] as [String: Any],
                                     PodcastIdentity.normalizeFeedURL(feed): ["newest": 5.0, "guids": ["a-1"]] as [String: Any]]
        let shows = [show("abspod:one", [episode("one-1", 10)]),
                     show("abspod:two", [episode("two-1", 20), episode("two-2", 30)]),
                     show("feed:a", feed: feed, [episode("a-1", 5), episode("a-2", 6)])]
        let run = PodcastRefreshService.look(at: shows, stored: stored, announces: { _ in true })
        #expect(run.news.map(\.title) == ["feed:a"], "old episodes were announced: \(run.news.map(\.title))")
        #expect(run.stored[""] == nil, "the shared baseline stays")
        #expect(run.stored.count == 3)
    }

    /// A feed without a title is named by its address in the app.
    @MainActor
    @Test("a message on the lock screen names a show without a title by its host, never by an address with access", arguments: [
        "https://anna:word@feeds.example/private.xml", "https://feeds.example/show.xml?token=abc",
    ])
    func theMessageNamesNoAddress(feed: String) {
        let before = PodcastShow(id: "feed:x", title: feed, author: nil, artworkURL: nil, description: nil, feedURL: feed,
                                 episodes: [episode("x-1", 5)])
        var after = before
        after.episodes.append(episode("x-2", 6))
        let first = PodcastRefreshService.look(at: [before], stored: [:], announces: { _ in true })
        let news = PodcastRefreshService.look(at: [after], stored: first.stored, announces: { _ in true }).news
        #expect(NewEpisodeDigest.message(for: news)?.title == "feeds.example")
        #expect(NewEpisodeDigest.message(for: news)?.target == .show(feedURL: feed), "the tap still finds its show")
    }

    @Test("a message about a show without a feed address leads to the latest episodes, not to a show with an empty address")
    func aShowWithoutAFeedLeadsToTheList() {
        let news = NewEpisodeDigest.Show(title: "S", feedURL: "", newCount: 1, newestEpisodeTitle: "E")
        #expect(NewEpisodeDigest.message(for: [news])?.target == .latestEpisodes)
    }
}

/// Tiny lock box so the @Sendable closures can record across executors.
/// Unchecked because all access goes through the NSLock below.
private nonisolated final class LockedBox<T>: @unchecked Sendable {
    private var value: T
    private let lock = NSLock()
    init(_ value: T) { self.value = value }
    func set(_ new: T) { lock.lock(); value = new; lock.unlock() }
    func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
}
#endif
