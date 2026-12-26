// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Combine
import Foundation
import Testing
@testable import Maer

/// A pass of the Pinchflat mirror moves its own group and nothing else: a
/// channel the person follows by hand stays theirs, with its sign-in, and a
/// pass whose server or account was left ends.
@MainActor
@Suite(.serialized, .ownStores)
struct PinchflatOwnSubscriptionTests {
    nonisolated private static let own = "https://tube.example/sources/1/feed.xml"
    nonisolated private static let new = "https://tube.example/sources/2/feed.xml"
    nonisolated private static let other = "https://tube.example/sources/3/feed.xml"
    private static let tag = PinchflatMirror.originTag(host: "127.0.0.1")

    /// The channel list as the server gives it.
    nonisolated private static func list(_ feeds: [String]) -> LoopbackServer.Reply {
        let outlines = feeds.map { #"<outline type="rss" text="Channel" xmlUrl="\#($0)"/>"# }.joined()
        return .answer(.file(Data(#"<?xml version="1.0"?><opml version="2.0"><body>\#(outlines)</body></opml>"#.utf8), type: "text/xml"))
    }

    /// Fetches of feeds that wait until the case opens them.
    @MainActor private final class HeldFeeds {
        private(set) var asked: [String] = []
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var isOpen = false
        func fetch(_ url: URL) async -> FeedFetchOutcome {
            asked.append(url.absoluteString)
            if !isOpen { await withCheckedContinuation { waiting.append($0) } }
            return .show(OwnPodcastStore.show(url.absoluteString))
        }
        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    /// Holds the answer of a server until the case opens it.
    nonisolated private final class Gate: Sendable {
        private let closed = DispatchSemaphore(value: 0)
        func open() { closed.signal() }
        /// A case that fails before it opens ends all the same.
        func pass() {
            _ = closed.wait(timeout: .now() + 30)
            closed.signal()
        }
    }

    /// A store of the case's own, connected to `server`; every feed answers.
    private static func with(_ server: LoopbackServer, user: String? = nil, password: String? = nil,
                             _ body: (PodcastSubscriptions) async throws -> Void) async throws {
        defer { server.stop() }
        try await OwnPodcastStore.run { subs in
            AppStorageKeys.set(true, for: AppStorageKeys.pinchflatEnabled)
            try #require(PinchflatClient.setServer(url: server.url(), routeToken: nil, user: user, password: password))
            subs._testFeedFetcher = { .show(OwnPodcastStore.show($0.absoluteString)) }
            try await body(subs)
        }
    }

    private static func followByHand(_ feed: String, in subs: PodcastSubscriptions) async throws {
        try #require(await subs.subscribeUnlessOnServer(urlString: feed, notesCloud: false) == .subscribed)
        try #require(subs.shows.contains { $0.origin == nil && $0.feedURL == feed }, "the precondition: it is followed by hand")
    }

    /// The silent pass of the session has not run yet.
    private static func forgetSilentPass() { PinchflatSync.silentPassTurn = nil }

    /// The silent pass of an account whose own shows and sign-ins are read.
    private static func silentPass() async { await PinchflatSync.mirrorSilentlyOnce { true } }

    /// The silent pass of the account signed in; it notes when it asks
    /// whether that one is read.
    private static func silentPass(of signed: Signed) async {
        await PinchflatSync.mirrorSilentlyOnce {
            signed.isAsked = true
            return await FeedAuthSync.shared.accountIsRead { await signed.session.accountIsRead(needed: $0) }
        }
    }

    /// The Mär Sync account of a case, changed as a sign-in changes it. The
    /// service is asked when the case says so (`refresh`).
    @MainActor private final class Signed {
        var identity: MaerSyncIdentity? = MaerSyncIdentity(service: "a-key", owner: "a")
        /// The pass asked whether this account is read.
        fileprivate(set) var isAsked = false
        private let transport = MaerSyncCarrierTests.FakeTransport()
        private(set) lazy var session = MaerSyncSession(
            transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
            access: { MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: Secret(UUID().uuidString)) },
            identity: { [unowned self] in identity }, deviceId: { "dev-a" }, defaults: AppStorageKeys.store)
        func change(to owner: String) {
            _ = session
            identity = MaerSyncIdentity(service: "a-key", owner: owner)
            session.reloadAccess()
        }
        /// From now on every question to the service fails.
        func leaveTheNetwork() { transport.offline = true }
        /// A document of choices at the service, so its first read is news.
        func writeChoices() {
            _ = transport.foreignWrite(kind: MaerSyncSession.choicesKind, scope: "", body: MaerSyncCarrierTests.FakeTransport.document("mine"))
        }
    }

    private static func group(_ subs: PodcastSubscriptions) -> [String] {
        subs.shows.filter { $0.origin == tag }.map(\.feedURL)
    }

    @Test("a channel followed by hand stays the person's, under either spelling of its address, also when the server drops it; a new one comes and goes with the server",
          arguments: [own, own.replacingOccurrences(of: "https://", with: "http://")])
    func theOwnChannelStays(asTheServerSpellsIt: String) async throws {
        let server = try await LoopbackServer.start { _ in Self.list([asTheServerSpellsIt, Self.new]) }
        try await Self.with(server) { subs in
            try await Self.followByHand(Self.own, in: subs)
            #expect(try await PinchflatSync.mirror() == 1, "the group counts the channel followed by hand")
            #expect(Self.group(subs) == [Self.new], "\(Self.group(subs))")
            #expect(subs.shows.contains { $0.feedURL == Self.own && $0.origin == nil }, "the mirror took the channel over")
            server.reply { _ in Self.list([Self.other]) }
            #expect(try await PinchflatSync.mirror() == 1)
            #expect(Self.group(subs) == [Self.other], "\(Self.group(subs))")
            #expect(subs.shows.contains { $0.feedURL == Self.own }, "the server's list took a subscription of the person")
        }
    }

    @Test("a channel the mirror brought and the person then follows is theirs: it leaves the group and stays when the server drops it")
    func aMirroredChannelFollowedByHandIsTheirs() async throws {
        let server = try await LoopbackServer.start { _ in Self.list([Self.own, Self.new]) }
        try await Self.with(server) { subs in
            try #require(try await PinchflatSync.mirror() == 2, "the precondition: the mirror brought both")
            _ = await subs.subscribeUnlessOnServer(urlString: Self.own, notesCloud: false)
            #expect(subs.isFollowedByHand(feedURL: Self.own), "the channel stayed the group's")
            #expect(try await PinchflatSync.mirror() == 1, "the next pass took it back")
            #expect(Self.group(subs) == [Self.new], "\(Self.group(subs))")
            server.reply { _ in Self.list([Self.other]) }
            #expect(try await PinchflatSync.mirror() == 1)
            #expect(Set(subs.shows.map(\.feedURL)) == [Self.own, Self.other], "the server took a channel the person follows")
        }
    }

    @Test("the group moves with its server to a new address and goes on leaving when the server drops a channel; one followed by hand stays")
    func theGroupMovesWithTheServer() async throws {
        let server = try await LoopbackServer.start { _ in Self.list([Self.own, Self.new, Self.other]) }
        try await Self.with(server) { subs in
            try await Self.followByHand(Self.own, in: subs)
            try #require(try await PinchflatSync.mirror() == 2, "the precondition: the group stands under the first address")
            PinchflatClient.disconnect()
            try #require(PinchflatClient.setServer(url: server.url(host: "localhost"), routeToken: nil, user: nil, password: nil))
            let moved = PinchflatMirror.originTag(host: "localhost")
            #expect(try await PinchflatSync.mirror() == 2, "the channels stay with the address before")
            #expect(Set(subs.shows.filter { $0.origin == moved }.map(\.feedURL)) == [Self.new, Self.other])
            server.reply { _ in Self.list([Self.other]) }
            #expect(try await PinchflatSync.mirror() == 1)
            #expect(Set(subs.shows.map(\.feedURL)) == [Self.own, Self.other], "\(subs.shows.map(\.feedURL))")
            #expect(subs.isFollowedByHand(feedURL: Self.own), "the move took the person's channel along")
        }
    }

    @Test("a channel the person follows while the pass still fetches it is theirs")
    func aTapDuringThePassWins() async throws {
        let server = try await LoopbackServer.start { _ in Self.list([Self.own]) }
        try await Self.with(server) { subs in
            let feeds = HeldFeeds()
            defer { feeds.open() }
            subs._testFeedFetcher = { await feeds.fetch($0) }
            let pass = Task { try await PinchflatSync.mirror() }
            await eventually("the pass fetches the channel") { feeds.asked.count == 1 }
            subs._testFeedFetcher = { .show(OwnPodcastStore.show($0.absoluteString)) }
            try await Self.followByHand(Self.own, in: subs)
            feeds.open()
            #expect(try await pass.value == 0)
            #expect(Self.group(subs).isEmpty, "the pass took the channel over")
        }
    }

    @Test("the sign-in the person gave a feed of the server stays; a new channel takes the server's")
    func theOwnSignInStays() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        let own = server.url("/sources/1/feed.xml").absoluteString, new = server.url("/sources/2/feed.xml").absoluteString
        server.reply { _ in Self.list([own, new]) }
        try await Self.with(server, user: "anna", password: "pf-value-1") { subs in
            try #require(PodcastFeedAuth.set(feedKey: PodcastIdentity.feedKey(own), user: "bert", password: "pf-value-2"))
            try await Self.followByHand(own, in: subs)
            try await PinchflatSync.mirror()
            #expect(PodcastFeedAuth.access(feedKey: PodcastIdentity.feedKey(own)) == .present(user: "bert", password: "pf-value-2"),
                    "the server's login went over the person's")
            #expect(PodcastFeedAuth.access(feedKey: PodcastIdentity.feedKey(new)) == .present(user: "anna", password: "pf-value-1"))
        }
    }

    @Test("hiding a channel again takes no subscription the person has by hand")
    func aHideLeavesTheOwnChannel() async throws {
        let server = try await LoopbackServer.start { _ in Self.list([Self.new]) }
        try await Self.with(server) { subs in
            try await Self.followByHand(Self.own, in: subs)
            PinchflatSync.hide(feedURL: Self.own, title: "Channel")
            #expect(subs.shows.map(\.feedURL) == [Self.own], "the hide took a subscription of the person")
            #expect(PinchflatSync.hiddenFeeds() == [Self.own])
            #expect(subs.isFollowedByHand(feedURL: Self.own), "the page would send the channel back to the hidden list")
        }
    }

    @Test("while the subscriptions here are not read, the pass follows nothing: one of the person's may be among them")
    func unreadSubscriptionsAreNotNone() async throws {
        let server = try await LoopbackServer.start { _ in Self.list([Self.new]) }
        try await Self.with(server) { subs in
            subs._testRowsUnread()
            let mirrored = try await PinchflatSync.mirror()
            #expect(mirrored == 0)
            #expect(subs.shows.isEmpty, "a channel came in beside rows nobody read")
        }
    }

    @Test("while a hand-over is held a pass asks nothing, signs in no feed and ends as a cancel; the silent one of the session runs once the shows are handed over")
    func aPassWaitsForTheHandOver() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        let channel = server.url("/sources/1/feed.xml").absoluteString
        server.reply { _ in Self.list([channel]) }
        try await Self.with(server, user: "anna", password: "pf-value-1") { subs in
            Self.forgetSilentPass()
            defer { Self.forgetSilentPass() }
            try #require(subs.follow(owner: "account-a"))
            subs._testSetLoaded(false)
            defer { subs._testSetLoaded(true) }
            try #require(!subs.follow(owner: "account-b", previous: "account-a"), "the precondition: the hand-over is held")
            await #expect(throws: CancellationError.self) { _ = try await PinchflatSync.mirror() }
            await Self.silentPass()
            #expect(server.requests.isEmpty, "the server was asked for the account before")
            #expect(PodcastFeedAuth.access(feedKey: PodcastIdentity.feedKey(channel)) == .absent, "a feed got the sign-in of the server")
            subs._testSetLoaded(true)
            await Self.silentPass()
            #expect(!subs.awaitsHandOver, "the pass did not try the hand-over")
            #expect(Self.group(subs) == [channel], "the one silent pass of the session was spent on the hold")
        }
    }

    @Test("the silent pass runs once for the account whose shows stand here: the next account gets the channels at the next opening, without a restart")
    func theSilentPassIsTheAccounts() async throws {
        let server = try await LoopbackServer.start { _ in Self.list([Self.new]) }
        try await Self.with(server) { subs in
            Self.forgetSilentPass()
            defer { Self.forgetSilentPass() }
            try #require(subs.follow(owner: "account-a"))
            for _ in 1...2 { await Self.silentPass() }
            try #require(Self.group(subs) == [Self.new], "the precondition: A has the channel")
            #expect(server.requests.count == 1, "the pass ran again for the same account")
            try #require(subs.follow(owner: "account-b"))
            try #require(subs.shows.isEmpty, "the precondition: B has none")
            for _ in 1...2 { await Self.silentPass() }
            #expect(Self.group(subs) == [Self.new], "B gets the channels only after a restart")
            #expect(server.requests.count == 2, "the pass ran \(server.requests.count - 1) times for B")
        }
    }

    @Test("a silent pass that ends at a change of account is not the one of the next account", arguments: Moment.allCases)
    func aSilentPassCutOffIsNotSpent(whileAsking moment: Moment) async throws {
        let gate = Gate()
        if moment == .feed { gate.open() }
        let server = try await LoopbackServer.start { _ in
            gate.pass()
            return Self.list([Self.new])
        }
        try await Self.with(server) { subs in
            Self.forgetSilentPass()
            let feeds = HeldFeeds()
            defer { gate.open(); feeds.open(); Self.forgetSilentPass() }
            subs._testFeedFetcher = { await feeds.fetch($0) }
            try #require(subs.follow(owner: "account-a"))
            let pass = Task { await Self.silentPass() }
            await eventually("the pass waits") { moment == .list ? !server.requests.isEmpty : !feeds.asked.isEmpty }
            try #require(subs.follow(owner: "account-b"))
            gate.open()
            feeds.open()
            await pass.value
            try #require(subs.shows.isEmpty, "the precondition: nothing of A's pass came to B")
            await Self.silentPass()
            #expect(Self.group(subs) == [Self.new], "A's pass was B's too")
        }
    }

    @Test("back at the first account while its first silent pass still waits: the second one is its own, and the end of the first does not spend or free it")
    func aWayBackDuringThePass() async throws {
        let gate = Gate()
        let server = try await LoopbackServer.start { _ in
            gate.pass()
            return Self.list([Self.new])
        }
        try await Self.with(server) { subs in
            Self.forgetSilentPass()
            defer { gate.open(); Self.forgetSilentPass() }
            try #require(subs.follow(owner: "account-a"))
            let first = Task { await Self.silentPass() }
            await eventually("the first pass waits") { server.requests.count == 1 }
            try #require(subs.follow(owner: "account-b"))
            try #require(subs.follow(owner: "account-a"))
            let second = Task { await Self.silentPass() }
            await eventually("the second pass waits") { server.requests.count == 2 }
            gate.open()
            await first.value
            await second.value
            #expect(Self.group(subs) == [Self.new], "the first account is back without its channels")
            await Self.silentPass()
            #expect(server.requests.count == 2, "the end of the first pass freed the second one's mark")
        }
    }

    @Test("back at the first account under a hold that cut off its silent pass: the tab hears that the hold is over, and the next pass brings the channels")
    func aWayBackUnderAHold() async throws {
        let gate = Gate()
        let server = try await LoopbackServer.start { _ in
            gate.pass()
            return Self.list([Self.new])
        }
        try await Self.with(server) { subs in
            Self.forgetSilentPass()
            defer { gate.open(); subs._testSetLoaded(true); Self.forgetSilentPass() }
            try #require(subs.follow(owner: "account-a"))
            let pass = Task { await Self.silentPass() }
            await eventually("the pass waits") { !server.requests.isEmpty }
            subs._testSetLoaded(false)
            try #require(!subs.follow(owner: "account-b", previous: "account-a"), "the precondition: the hand-over is held")
            subs._testSetLoaded(true)
            var told = 0
            let watcher = subs.objectWillChange.sink { told += 1 }
            try #require(subs.follow(owner: "account-a"))
            #expect(told > 0, "a tab that stands open does not hear that the hold is over")
            watcher.cancel()
            try #require(!subs.awaitsHandOver)
            gate.open()
            await pass.value
            await Self.silentPass()
            #expect(Self.group(subs) == [Self.new], "the pass cut off was the only one")
        }
    }

    @Test("a silent pass that ends because the source was off for a moment is not spent, though the account stayed")
    func aPassCutOffByTheSwitchIsNotSpent() async throws {
        let gate = Gate()
        let server = try await LoopbackServer.start { _ in
            gate.pass()
            return Self.list([Self.new])
        }
        try await Self.with(server) { subs in
            Self.forgetSilentPass()
            defer { gate.open(); Self.forgetSilentPass() }
            let pass = Task { await Self.silentPass() }
            await eventually("the pass waits") { !server.requests.isEmpty }
            AppStorageKeys.set(false, for: AppStorageKeys.pinchflatEnabled)
            gate.open()
            await pass.value
            try #require(subs.shows.isEmpty, "the precondition: the pass ended")
            AppStorageKeys.set(true, for: AppStorageKeys.pinchflatEnabled)
            await Self.silentPass()
            #expect(Self.group(subs) == [Self.new], "the next time the tab is chosen brings nothing")
        }
    }

    @Test("after a change of account the silent pass waits until the shows and sign-ins of the new one are read: a channel it follows by hand stays its own, with its sign-in")
    func thePassWaitsForTheAccountsOwn() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        let own = server.url("/sources/1/feed.xml").absoluteString, new = server.url("/sources/2/feed.xml").absoluteString
        server.reply { _ in Self.list([own, new]) }
        try await Self.with(server, user: "anna", password: "pf-value-1") { subs in
            Self.forgetSilentPass()
            defer { Self.forgetSilentPass() }
            let signed = Signed()
            try #require(subs.follow(owner: "account-a"))
            signed.change(to: "b")
            try #require(subs.follow(owner: "account-b"))
            signed.session.onChoicesChange = { subs.adoptCloudSubscriptions(added: [(own, 1_000)], removed: []) }
            signed.session.feedAuthFamily.onChange = {
                PodcastFeedAuth.set(feedKey: PodcastIdentity.feedKey(own), user: "bert", password: "pf-value-2")
            }
            signed.writeChoices()
            let pass = Task { await Self.silentPass(of: signed) }
            await eventually("the pass begins") { signed.isAsked || !server.requests.isEmpty }
            #expect(server.requests.isEmpty, "the server was asked before the account's own shows were read")
            await signed.session.refresh(by: "witness")
            await pass.value
            #expect(Self.group(subs) == [new], "\(Self.group(subs))")
            #expect(subs.isFollowedByHand(feedURL: own), "the account's own subscription came into the group")
            #expect(PodcastFeedAuth.access(feedKey: PodcastIdentity.feedKey(own)) == .present(user: "bert", password: "pf-value-2"),
                    "the server's login went over the account's own")
        }
    }

    @Test("a silent pass that waits for an account asks nothing once the shows are another one's, and the next account gets its own",
          arguments: [true, false])
    func aWaitEndsWithItsAccount(theSessionChangesToo: Bool) async throws {
        let server = try await LoopbackServer.start { _ in Self.list([Self.new]) }
        try await Self.with(server) { subs in
            Self.forgetSilentPass()
            defer { Self.forgetSilentPass() }
            let signed = Signed()
            try #require(subs.follow(owner: "account-a"))
            signed.change(to: "b")
            try #require(subs.follow(owner: "account-b"))
            let pass = Task { await Self.silentPass(of: signed) }
            await eventually("the pass begins") { signed.isAsked || !server.requests.isEmpty }
            try #require(subs.follow(owner: "account-c"))
            if theSessionChangesToo { signed.change(to: "c") } else { await signed.session.refresh(by: "witness") }
            await pass.value
            #expect(server.requests.isEmpty, "the pass of the account before asked the server")
            await Self.silentPass()
            #expect(Self.group(subs) == [Self.new], "the next account gets no channels")
            #expect(server.requests.count == 1)
        }
    }

    @Test("a channel the person follows that could not be followed here yet stays theirs, with its sign-in, also while its next attempt still runs", arguments: [true, false])
    func aWaitingFeedIsThePersons(theNextAttemptRuns: Bool) async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        let own = server.url("/sources/1/feed.xml").absoluteString, new = server.url("/sources/2/feed.xml").absoluteString
        let key = PodcastIdentity.feedKey(own)
        server.reply { _ in Self.list([own, new]) }
        try await Self.with(server, user: "anna", password: "pf-value-1") { subs in
            let feeds = HeldFeeds()
            defer { feeds.open() }
            subs._testFeedFetcher = { _ in .status(401) }
            await subs.adoptCloudSubscriptions(added: [(own, 1_000)], removed: []).value
            try #require(subs.feedsNotFollowed[key] != nil, "the precondition: the feed waits for its sign-in")
            try #require(PodcastFeedAuth.set(feedKey: key, user: "bert", password: "pf-value-2"))
            var attempt: Task<Void, Never>?
            if theNextAttemptRuns {
                subs._testFeedFetcher = { await feeds.fetch($0) }
                attempt = subs.retryAdoption(feedKey: key)
                await eventually("the next attempt runs") { feeds.asked.count == 1 }
            }
            subs._testFeedFetcher = { .show(OwnPodcastStore.show($0.absoluteString)) }
            try await PinchflatSync.mirror()
            #expect(Self.group(subs) == [new], "\(Self.group(subs))")
            #expect(PodcastFeedAuth.access(feedKey: key) == .present(user: "bert", password: "pf-value-2"),
                    "the server's login went over the person's")
            feeds.open()
            // may be nil: the second case makes no attempt
            await attempt?.value
            #expect(subs.isFollowedByHand(feedURL: own) == theNextAttemptRuns)
            #expect(subs.standsAsNotFollowed(feedURL: own) != theNextAttemptRuns)
            subs.removeNotFollowed(feedKey: key)
            #expect(!subs.standsAsNotFollowed(feedURL: own), "a dismissed one is shown nowhere")
        }
    }

    @Test("a silent pass that waits for an account goes on when the sync switch goes off meanwhile")
    func theSwitchEndsTheWait() async throws {
        let server = try await LoopbackServer.start { _ in Self.list([Self.new]) }
        try await Self.with(server) { subs in
            Self.forgetSilentPass()
            defer { Self.forgetSilentPass() }
            let signed = Signed()
            signed.change(to: "b")
            signed.leaveTheNetwork()
            let pass = Task { await Self.silentPass(of: signed) }
            await eventually("the pass begins") { signed.isAsked }
            AppStorageKeys.set(false, for: AppStorageKeys.podcastICloudSync)
            await signed.session.refresh(by: "witness")
            await pass.value
            #expect(Self.group(subs) == [Self.new])
        }
    }

    @Test("with the sync switch off, or without a change of account in this run, the silent pass waits for no round", arguments: [true, false])
    func noRoundToWaitFor(switchOff: Bool) async throws {
        let server = try await LoopbackServer.start { _ in Self.list([Self.new]) }
        try await Self.with(server) { subs in
            Self.forgetSilentPass()
            defer { Self.forgetSilentPass() }
            let signed = Signed()
            if switchOff {
                AppStorageKeys.set(false, for: AppStorageKeys.podcastICloudSync)
                signed.change(to: "b")
            }
            await Self.silentPass(of: signed)
            #expect(Self.group(subs) == [Self.new])
        }
    }

    @Test("a silent pass goes on when the page that asked for it goes")
    func aSilentPassOutlivesItsPage() async throws {
        let gate = Gate()
        let server = try await LoopbackServer.start { _ in
            gate.pass()
            return Self.list([Self.new])
        }
        try await Self.with(server) { subs in
            Self.forgetSilentPass()
            defer { gate.open(); Self.forgetSilentPass() }
            let page = Task { await Self.silentPass() }
            await eventually("the pass waits") { !server.requests.isEmpty }
            page.cancel()
            gate.open()
            await page.value
            #expect(Self.group(subs) == [Self.new], "the one silent pass was lost with its page")
        }
    }

    @Test("Fence: the Podcasts tab asks for the silent pass each time it is chosen, when the shows change hands and once a held hand-over is done", .needsTheSources)
    func theTabAsksForEachAccount() throws {
        let tab = try PodcastsTabOrderTests.source("Sources/Views/PodcastsView.swift")
        #expect(tab.contains(#".task(id: "\(isActive) \(subs.awaitsHandOver) \(subs.stockTurn)") {"#)
                    && tab.contains("if isActive { await PinchflatSync.mirrorSilentlyOnce() }"),
                "a tab that stays open asks once, for the first account alone")
    }

    nonisolated enum Moment: CaseIterable, Sendable { case list, feed }
    nonisolated enum Change: CaseIterable, Sendable { case disconnected, anotherServer, anotherAccount }

    @Test("a pass whose server is disconnected or replaced, or whose account changes, while it waits follows nothing more, signs in no feed and ends as a cancel",
          arguments: Moment.allCases, Change.allCases)
    func aChangeEndsThePass(whileAsking moment: Moment, change: Change) async throws {
        let gate = Gate()
        if moment == .feed { gate.open() }
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        let first = server.url("/sources/1/feed.xml").absoluteString, second = server.url("/sources/2/feed.xml").absoluteString
        server.reply { _ in
            gate.pass()
            return Self.list([first, second])
        }
        try await Self.with(server, user: "anna", password: "pf-value-1") { subs in
            let feeds = HeldFeeds()
            defer { gate.open(); feeds.open() }
            subs._testFeedFetcher = { await feeds.fetch($0) }
            try #require(subs.follow(owner: "account-a"))
            let pass = Task { try await PinchflatSync.mirror() }
            await eventually("the pass waits") { moment == .list ? !server.requests.isEmpty : !feeds.asked.isEmpty }
            switch change {
            case .disconnected: PinchflatClient.disconnect()
            case .anotherServer:
                try #require(PinchflatClient.setServer(url: server.url(host: "localhost"), routeToken: nil, user: nil, password: nil))
            case .anotherAccount: try #require(subs.follow(owner: "account-b"))
            }
            gate.open()
            feeds.open()
            await #expect(throws: CancellationError.self) { _ = try await pass.value }
            #expect(subs.shows.isEmpty, "channels of the pass before came in: \(subs.shows.map(\.feedURL))")
            #expect(feeds.asked.count == (moment == .list ? 0 : 1), "it went on asking: \(feeds.asked)")
            if moment == .list {
                #expect(PodcastFeedAuth.access(feedKey: PodcastIdentity.feedKey(first)) == .absent, "a feed got the sign-in of the server")
            }
        }
    }
}
#endif
