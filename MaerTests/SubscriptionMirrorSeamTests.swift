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
@Suite(.serialized, .ownStores)
struct SubscriptionMirrorSeamTests {
    /// Each step of the pass is asked of the server handed in: the refresh
    /// before anything is compared, the create, and the listening history at
    /// the end. A step that reached the app's server instead is missing here.
    @Test("the pass takes every step at the server handed in: refresh, create without a download of its own, history last")
    func thePassTakesItsServer() async {
        let server = Server()
        let report = await PodcastSubscriptionSync.reconcile(server: server, localShows: { [show("n", "https://feed.example/new.xml")] },
                                                             reason: Self.free)
        #expect(server.steps == ["refresh", "create", "history"], "\(server.steps)")
        #expect(server.created == ["https://feed.example/new.xml"] && report.pushed == 1)
        #expect(server.autoDownloads == [false], "the server was told to download by itself")
        let without = Server()
        without.hasPodcasts = false
        _ = await PodcastSubscriptionSync.reconcile(server: without, localShows: { [show("n", "https://feed.example/new.xml")] },
                                                    reason: Self.free)
        #expect(without.steps.isEmpty, "a server without podcasts was asked: \(without.steps)")
    }

    /// The pass asks the rule for every feed with the switch of the server
    /// signed in: what stays home is counted and never created.
    @Test("a feed that stays home is never created: private ones only with the switch of this server, a login and an own feed never",
          arguments: [false, true])
    func whatStaysHomeIsNotCreated(privateFeedsTravel: Bool) async {
        let address = "https://abs.example"
        AppStorageKeys.set(address, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.setAbsPrivateFeeds(privateFeedsTravel, server: address)
        let reasons: [String: PodcastSubscriptions.HomeReason] = [
            "https://feed.example/login.xml": .login, "https://feed.example/access.xml": .accessInAddress,
            "https://feed.example/premium.xml": .premium, "https://feed.example/own.xml": .ownServer,
            "https://feed.example/mirrored.xml": .mirrored,
        ]
        let local = (reasons.keys.sorted() + ["https://feed.example/free.xml"]).map { show($0, $0) }
        let server = Server()
        let report = await PodcastSubscriptionSync.reconcile(server: server, localShows: { local }, reason: { reasons[$0] })
        let free = ["https://feed.example/free.xml"], priced = ["https://feed.example/access.xml", "https://feed.example/premium.xml"]
        #expect(Set(server.created) == Set(privateFeedsTravel ? priced + free : free), "\(server.created)")
        #expect(report.keptHome == (privateFeedsTravel ? 3 : 5))
        #expect(report.keptPrivate == (privateFeedsTravel ? 0 : 3) && report.keptLogin == (privateFeedsTravel ? 1 : 0),
                "private=\(report.keptPrivate) login=\(report.keptLogin)")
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
        var unreadFeedKeys: Set<String> = []
        var created: [String] = []
        var reactivated: [String] = []
        var covers: [String] = []
        var steps: [String] = []
        var autoDownloads: [Bool] = []
        /// What the server answers to a create instead of taking it.
        var refusal: String?
        /// Runs while a create is under way.
        var onCreate: () -> Void = {}
        /// Runs while the shows are read.
        var onRefresh: () -> Void = {}
        func refresh() async {
            steps.append("refresh")
            onRefresh()
        }
        func setArchived(_ showId: String, _ archived: Bool) {
            if archived { archivedShowIds.insert(showId) } else { archivedShowIds.remove(showId); reactivated.append(showId) }
        }
        func updateShowCover(showId: String, coverURL: String) async { covers.append(showId) }
        func subscribeOnServer(feedURL: String, coverURL: String?, autoDownload: Bool) async -> String? {
            steps.append("create")
            created.append(feedURL)
            autoDownloads.append(autoDownload)
            onCreate()
            return refusal
        }
        func pushLocalHistoryToServer() async { steps.append("history") }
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

    @Test("what was not created and why stands in the line of the page")
    func theLineNamesWhatFailed() async {
        let missed = Server()
        missed.lastRefreshMissed = 1
        missed.shows = [show("srv", "https://feed.example/held.xml")]
        let held = await PodcastSubscriptionSync.reconcile(server: missed, localShows: { [show("n", "https://feed.example/new.xml")] }, reason: Self.free)
        #expect(held.summary == [String(localized: "\(1) not transferred"), String(localized: "Audiobookshelf did not send all of its podcasts. To avoid duplicates, Mär held some back. Try again later.")].joined(separator: "\n"))
        let synced = await PodcastSubscriptionSync.reconcile(server: missed, localShows: { [show("h", "https://feed.example/held.xml")] }, reason: Self.free)
        #expect(synced.summary == [String(localized: "\(1) already synced"), String(localized: "Audiobookshelf did not send all of its podcasts. Try again later.")].joined(separator: "\n"),
                "nothing was held back, and an unread server does not read as compared")
        let refusing = Server()
        refusing.refusal = "No (507)"
        let refused = await PodcastSubscriptionSync.reconcile(server: refusing, localShows: { [show("n", "https://feed.example/new.xml")] }, reason: Self.free)
        #expect(refused.summary == [String(localized: "\(1) not transferred"), "n: No (507)"].joined(separator: "\n"))
    }

    @Test("a show the server names and could not read is not created a second time, the others are")
    func aNamedShowIsNotCreatedTwice() async {
        let server = Server()
        server.unreadFeedKeys = [PodcastIdentity.feedKey("https://feed.example/broken.xml")]
        let report = await PodcastSubscriptionSync.reconcile(server: server, localShows: {
            [show("b", "https://feed.example/broken.xml"), show("n", "https://feed.example/new.xml")]
        }, reason: Self.free)
        #expect(server.created == ["https://feed.example/new.xml"], "\(server.created)")
        #expect(report.heldBack == 1 && !report.serverRead, "the page does not say why one was held back")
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

    @Test("a pass ends with the account it began for: nothing more is created at the next one, no history goes there, and the page says so",
          arguments: [true, false], [true, false])
    func aChangedAccountEndsThePass(anotherServer: Bool, duringTheRead: Bool) async {
        AbsSignIn.hold()
        let server = Server()
        let change: () -> Void = { if anotherServer { AbsSignIn.hold("anna", at: "https://two.example") } else { AbsSignIn.replace() } }
        if duringTheRead { server.onRefresh = change } else { server.onCreate = change }
        let report = await PodcastSubscriptionSync.reconcile(server: server, localShows: {
            [show("a", "https://feed.example/a.xml"), show("b", "https://feed.example/b.xml")]
        }, reason: Self.free)
        #expect(server.steps == (duringTheRead ? ["refresh"] : ["refresh", "create"]), "\(server.steps)")
        #expect(report.pushed == (duringTheRead ? 0 : 1))
        #expect(report.summary?.hasSuffix(ErrorSentence.of(SignInLeft())) == true, "the pass reads as one that came to its end: \(report.summary ?? "no sentence")")
    }

    @Test("the switch for private feeds is the one of the server the pass began at")
    func thePrivateSwitchIsOfTheServerAsked() async {
        AbsSignIn.hold()
        AppStorageKeys.setAbsPrivateFeeds(true, server: "https://two.example")
        let server = Server()
        server.onRefresh = { AbsSignIn.hold("anna", at: "https://two.example") }
        _ = await PodcastSubscriptionSync.reconcile(server: server, localShows: { [show("p", "https://feed.example/p.xml")] },
                                                    reason: { _ in .premium })
        #expect(server.created.isEmpty, "a private feed went by the switch of the next server")
    }
}
#endif
