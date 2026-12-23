// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import UserNotifications
import Testing
@testable import Maer

/// One message per refresh run. The three cases and where each one leads.
///
/// Measured before the change: the refresh bundled per SHOW and posted in a
/// loop, so five shows with new episodes meant five messages and five sounds.
struct NewEpisodeDigestTests {
    private func show(_ title: String, count: Int, newest: String = "",
                      feed: String = "https://feed") -> NewEpisodeDigest.Show {
        NewEpisodeDigest.Show(title: title, feedURL: feed,
                              newCount: count, newestEpisodeTitle: newest)
    }

    @Test("one new episode is worth naming")
    func singleEpisode() throws {
        let message = try #require(NewEpisodeDigest.message(
            for: [show("Lage der Nation", count: 1, newest: "LdN400")]))
        #expect(message.title == "Lage der Nation")
        #expect(message.body == "LdN400")
        #expect(message.target == .show(feedURL: "https://feed"))
    }

    @Test("several episodes of one show are counted under its name")
    func severalEpisodesOneShow() throws {
        let message = try #require(NewEpisodeDigest.message(
            for: [show("Lage der Nation", count: 3, newest: "LdN400")]))
        #expect(message.title == "Lage der Nation")
        #expect(message.body.contains("3"))
        // Still ONE show, so the target stays that show. The count does not
        // turn it into a collection.
        #expect(message.target == .show(feedURL: "https://feed"))
    }

    @Test("several shows can only be counted — and lead to the list")
    func severalShows() throws {
        let message = try #require(NewEpisodeDigest.message(for: [
            show("A", count: 2, feed: "https://a"),
            show("B", count: 1, feed: "https://b"),
            show("C", count: 4, feed: "https://c"),
        ]))
        // 7 episodes in 3 shows. Both numbers are in the line.
        #expect(message.body.contains("7"))
        #expect(message.body.contains("3"))
        #expect(message.target == .latestEpisodes)
    }

    @Test("nothing to say means no message")
    func nothingToSay() {
        #expect(NewEpisodeDigest.message(for: []) == nil)
        // A show without new episodes must not produce one either.
        #expect(NewEpisodeDigest.message(for: [show("A", count: 0)]) == nil)
    }

    // MARK: What a message carries for its tap

    private static let paid = "https://user:pw@paid.example/feed?token=abc"

    /// The shows a device holds, and how often it read the server's.
    @MainActor
    private final class Device {
        var feeds = ["https://other.example/feed"]
        var reads = 0
    }

    /// What the system holds of the message about one show.
    @MainActor
    private func carried(_ feed: String) throws -> [AnyHashable: Any] {
        let message = try #require(NewEpisodeDigest.message(for: [show("Paid", count: 1, newest: "One", feed: feed)]))
        return PodcastRefreshService.content(of: message).userInfo
    }

    @Test("a message carries no part of its show's address, and its tap opens that show")
    @MainActor
    func theMessageCarriesNoAddress() async throws {
        let payload = try carried(Self.paid)
        #expect(!payload.isEmpty, "the tap has to guess what the message was about")
        for part in ["paid.example", "token", "pw", "http"] {
            #expect(!"\(payload)".contains(part), "the message carries \(payload)")
        }
        let opened = await NewEpisodeDigest.feedURL(of: NewEpisodeDigest.target(payload: payload),
                                                    feeds: { ["", "https://other.example/feed", Self.paid] }, readsServer: {})
        #expect(opened == Self.paid)
    }

    @Test("a show only the server knows is found once its shows were read; one nobody holds any more leads to the latest episodes",
          arguments: [true, false])
    @MainActor
    func aShowOfTheServerIsReadFirst(serverHasIt: Bool) async throws {
        let target = NewEpisodeDigest.target(payload: try carried(Self.paid))
        let device = Device()
        let opened = await NewEpisodeDigest.feedURL(of: target, feeds: { device.feeds }, readsServer: {
            device.reads += 1
            if serverHasIt { device.feeds.append(Self.paid) }
        })
        #expect(opened == (serverHasIt ? Self.paid : nil))
        #expect(device.reads == 1)
    }

    @Test("a message an earlier version delivered still opens its show, followed or not")
    @MainActor
    func anOlderMessageOpensItsShow() async {
        let target = NewEpisodeDigest.target(payload: ["maerPodcastFeedURL": Self.paid])
        let opened = await NewEpisodeDigest.feedURL(of: target, feeds: { [] }, readsServer: {})
        #expect(opened == Self.paid)
    }

    @Test("a collected message leads to the latest episodes")
    @MainActor
    func aCollectedMessageOpensTheList() async throws {
        let message = try #require(NewEpisodeDigest.message(for: [show("A", count: 1, feed: "https://a"), show("B", count: 1, feed: "https://b")]))
        let target = NewEpisodeDigest.target(payload: PodcastRefreshService.content(of: message).userInfo)
        #expect(target == .latestEpisodes)
        #expect(await NewEpisodeDigest.feedURL(of: target, feeds: { ["https://a", "https://b"] }, readsServer: {}) == nil)
    }

    /// Shows without news do not count towards the "several shows" case.
    /// Otherwise one new episode would be announced as a collection.
    @Test("empty shows drop out of the decision")
    func emptyShowsDropOut() throws {
        let message = try #require(NewEpisodeDigest.message(for: [
            show("Quiet", count: 0, feed: "https://quiet"),
            show("Loud", count: 1, newest: "Episode 1", feed: "https://loud"),
        ]))
        #expect(message.title == "Loud")
        #expect(message.target == .show(feedURL: "https://loud"))
    }

    @Test("the target of the message about new episodes logs its page, never the address of the show")
    func theTargetLogsNoAddress() {
        let target = NewEpisodeDigest.Target.show(feedURL: "https://user:pw@paid.example/feed?token=abc")
        #expect(target.logged == "show")
        #expect(NewEpisodeDigest.Target.latestEpisodes.logged == "latestEpisodes")
    }
}
