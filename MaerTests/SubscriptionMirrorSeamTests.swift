// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The pass that mirrors local subscriptions to Audiobookshelf takes its
/// server and its local shows from the caller (`reconcile(…server:localShows:)`),
/// so a witness drives it with a server of its own.
@MainActor
@Suite(.serialized)
struct SubscriptionMirrorSeamTests {
    @Test("the body of the pass names neither the server's nor the subscriptions' shared object", .needsTheSources)
    func thePassTakesItsServer() throws {
        let text = SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Providers/PodcastSubscriptionSync.swift")))
        let head = try #require(text.range(of: "static func reconcile("))
        let open = try #require(text[head.upperBound...].range(of: ") async -> Report {"))
        let body = text[open.upperBound...]
        #expect(!body.contains("ABSPodcastProvider.shared"), "the pass reaches the server by itself")
        #expect(!body.contains("PodcastSubscriptions.shared"), "the pass reaches the subscriptions by itself")
        #expect(!body.contains("PodcastSubscriptions.homeReason("), "the pass asks the device's store, servers and keychain by itself")
    }

    /// The reason of a witness for its feeds: free, set here, so no marking,
    /// own server or sign-in an earlier run left decides the pass.
    private static func free(_ feedURL: String) -> PodcastSubscriptions.HomeReason? { nil }

    /// The pass of the app hands in no reason and asks the app's rule. A
    /// login before the host is the first step of that rule, read from the
    /// address alone, so no stored state decides it: the app keeps the feed
    /// home, a witness's own reason lets it go.
    @Test("the pass without a reason of its own asks the app's rule: a feed with a login before its host stays home")
    func thePassAsksTheAppsRuleByDefault() async {
        let local = [show("login", "https://user:secret@feed.example/\(UUID().uuidString).xml")]
        let kept = Server()
        let report = await PodcastSubscriptionSync.reconcile(server: kept, localShows: { local })
        #expect(kept.created.isEmpty, "the pass of the app created a feed with a login")
        #expect(report.keptHome == 1)
        let witness = Server()
        _ = await PodcastSubscriptionSync.reconcile(server: witness, localShows: { local }, reason: Self.free)
        #expect(witness.created.count == 1, "the reason of the witness does not reach the pass")
    }

    /// A server held in memory: the shows it holds, the archived ones, and
    /// what the pass asked of it.
    final class Server: SubscriptionMirrorServer {
        var hasPodcasts = true
        var shows: [PodcastShow] = []
        var archivedShowIds: Set<String> = []
        var lastRefreshMissed = 0
        var created: [String] = []
        var reactivated: [String] = []
        var covers: [String] = []
        func refresh() async {}
        func setArchived(_ showId: String, _ archived: Bool) {
            if archived { archivedShowIds.insert(showId) } else { archivedShowIds.remove(showId); reactivated.append(showId) }
        }
        func updateShowCover(showId: String, coverURL: String) async { covers.append(showId) }
        func subscribeOnServer(feedURL: String, coverURL: String?, autoDownload: Bool) async -> String? {
            created.append(feedURL)
            return nil
        }
        func pushLocalHistoryToServer() async {}
    }

    private func show(_ id: String, _ feedURL: String) -> PodcastShow {
        PodcastShow(id: id, title: id, author: nil, artworkURL: "https://cover.example/\(id).jpg", description: nil,
                    feedURL: feedURL, episodes: [])
    }

    @Test("two local subscriptions of the same feed create one show on the server")
    func oneFeedIsCreatedOnce() async {
        let server = Server()
        let local = [show("a", "https://Feed.Example/show.xml"), show("b", "https://feed.example/show.xml?utm_source=app")]
        let report = await PodcastSubscriptionSync.reconcile(server: server, localShows: { local }, reason: Self.free)
        #expect(server.created.count == 1, "one feed was created \(server.created.count) times")
        #expect(report.pushed == 1)
    }

    @Test("an archived show on the server is made active again, not created anew")
    func anArchivedShowIsReactivated() async {
        let server = Server()
        server.shows = [show("srv-1", "https://feed.example/kept.xml")]
        server.archivedShowIds = ["srv-1"]
        let report = await PodcastSubscriptionSync.reconcile(server: server, localShows: { [show("l", "https://feed.example/kept.xml")] },
                                                             reason: Self.free)
        #expect(server.reactivated == ["srv-1"] && server.created.isEmpty, "the archived show was created anew")
        #expect(report.reactivated == 1)
    }

    @Test("a feed already on the server counts as synced, and its cover goes only when asked")
    func aSyncedFeedSendsItsCoverOnlyWhenAsked() async {
        let server = Server()
        server.shows = [show("srv-2", "https://feed.example/there.xml")]
        let local = [show("l", "https://feed.example/there.xml")]
        let quiet = await PodcastSubscriptionSync.reconcile(server: server, localShows: { local }, reason: Self.free)
        #expect(quiet.alreadySynced == 1 && server.covers.isEmpty, "a cover went without being asked")
        _ = await PodcastSubscriptionSync.reconcile(refreshExistingCovers: true, server: server, localShows: { local },
                                                    reason: Self.free)
        #expect(server.covers == ["srv-2"], "the asked cover did not go")
    }

    @Test("after a refresh that missed a show nothing is created")
    func nothingIsCreatedAfterAMissedRefresh() async {
        let server = Server()
        server.lastRefreshMissed = 1
        let report = await PodcastSubscriptionSync.reconcile(server: server, localShows: { [show("n", "https://feed.example/new.xml")] },
                                                             reason: Self.free)
        #expect(server.created.isEmpty, "a show was created after a refresh that missed one")
        #expect(report.heldBack == 1)
    }
}
#endif
