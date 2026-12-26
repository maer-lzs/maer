// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// gpodder conflict resolution: per-feed keep-local / take-server / union
/// default converge to the expected state + apply actions.
struct GPodderConflictResolutionTests {
    let local: Set<String> = ["a", "b"]     // local-only: a ; shared: b
    let server: Set<String> = ["b", "c"]    // server-only: c ; shared: b

    @Test("conflicting feeds: only here, then only on the server, each sorted")
    func conflicts() {
        let both = GPodderConflictResolution.conflictingFeeds(local: local, server: server)
        #expect(both.localOnly == ["a"] && both.serverOnly == ["c"])
        // The page shows two sections, not one merged list: "c" here and "a"
        // there stay apart, whatever their order.
        let apart = GPodderConflictResolution.conflictingFeeds(local: ["c", "d"], server: ["a"])
        #expect(apart.localOnly == ["c", "d"] && apart.serverOnly == ["a"])
    }

    /// The page shows the feeds of `conflictingFeeds`, and the apply decides
    /// the same feeds, so a feed can never be decided that the page did not
    /// show, or shown and then not decided. Every pair of sets over three
    /// feeds, with every feed kept and with none.
    @Test("the apply decides exactly the feeds the page shows")
    func oneRootForTheConflicts() {
        let feeds = ["a", "b", "c"]
        let sets: [Set<String>] = (0..<8).map { bits in Set(feeds.indices.filter { (bits >> $0) & 1 == 1 }.map { feeds[$0] }) }
        for local in sets {
            for server in sets {
                let shown = GPodderConflictResolution.conflictingFeeds(local: local, server: server)
                for kept in [true, false] {
                    let keep = Dictionary(uniqueKeysWithValues: feeds.map { ($0, kept) })
                    let choices = GPodderConflictResolution.choices(keep: keep, local: local, server: server)
                    let does = GPodderConflictResolution.resolve(local: local, server: server, choices: choices)
                    let here = does.addToServer.union(does.unsubscribeLocally)
                    let there = does.subscribeLocally.union(does.removeFromServer)
                    #expect(here == Set(shown.localOnly) && there == Set(shown.serverOnly),
                            "local \(local.sorted()) server \(server.sorted()) kept \(kept)")
                    let leaves = !does.unsubscribeLocally.isEmpty || !does.removeFromServer.isEmpty
                    let differs = !shown.localOnly.isEmpty || !shown.serverOnly.isEmpty
                    #expect(leaves == (!kept && differs), "a kept feed leaves, or one not kept stays")
                }
            }
        }
    }

    /// The synced set is built from what landed: a feed taken from the
    /// server counts only once it was subscribed here, as in the ordinary
    /// round.
    @Test("the reconciled set takes from the server only what was subscribed here")
    func theSyncedSetTakesOnlyWhatWasSubscribed() {
        let actions = GPodderConflictResolution.resolve(local: local, server: server, choices: [:])
        #expect(actions.subscribeLocally == ["c"], "the precondition: c is taken from the server")
        #expect(GPodderConflictResolution.synced(actions, subscribed: []) == ["a", "b"])
        #expect(GPodderConflictResolution.synced(actions, subscribed: ["c"]) == actions.converged)
        #expect(GPodderConflictResolution.synced(actions, subscribed: ["z"]) == ["a", "b"], "a feed nobody took counted")
    }

    /// The three ways a feed taken from the server does not land here, each
    /// through the sheet and then three ordinary rounds: the server keeps
    /// the feed and gets no removal from this device. A set out one is said.
    @Test("after resolving, the gpodder server gets no removal for a subscription that did not arrive here",
          .ownStores, arguments: NotLanded.allCases)
    @MainActor
    func aFeedThatDidNotLandHereIsNotRemovedFromTheServer(_ why: NotLanded) async throws {
        try await OwnPodcastStore.run { subs in
            let feed = "https://resolve.example/feed.xml"
            let norm = PodcastIdentity.normalizeFeedURL(feed)
            subs.serverShowsRead = { why != .setOut }
            subs.serverShowsWhole = { true }
            subs.serverShows = { why == .held ? [ServerHeldImportTests.serverShow(feedURL: feed, title: "Server Show")] : [] }
            subs._testFeedFetcher = { _ in .failed(.timeout) }
            let snapshot = GPodderSync.ConflictSnapshot(localNorms: [], serverNorms: [norm], localRaw: [:], serverRaw: [norm: feed])
            let actions = GPodderConflictResolution.resolve(local: [], server: [norm], choices: [:])
            #expect(actions.subscribeLocally == [norm], "the precondition: the feed is taken from the server")
            let sync = GPodderSync()
            let error = await sync.applyConflictResolution(actions, snapshot: snapshot, rest: .runs) { _, _ in }
            #expect(error == (why == .failed ? GPodderSync.notAllSubscribedSentence : nil),
                    "a feed that could not be subscribed is not said")
            #expect(AppStorageKeys.stringArray(AppStorageKeys.gpodderLastSyncedFeeds) == [],
                    "a feed that did not land here counts as synced")
            // Set out: Audiobookshelf could not be read, and the person hears it.
            #expect(subs.serverUnreadNotice == (why == .setOut))
            // Three ordinary rounds: a removal toward the server waits for a
            // second confirming round, so only the third could send one.
            let gpodder = SubscriptionFamilyServerTests.FakeGPodder([feed])
            for _ in 0..<3 { _ = try await sync.syncSubscriptions(gpodder) }
            #expect(gpodder.server == [feed], "the server lost the feed")
            #expect(gpodder.uploads.isEmpty, "this device sent the server a change: \(gpodder.uploads)")
            #expect(subs.shows.isEmpty, "the precondition: the feed did not land here")
        }
    }

    /// Why a feed taken from the server is not subscribed here: held on
    /// Audiobookshelf, a failed fetch, or set out because Audiobookshelf
    /// could not be read.
    enum NotLanded: CaseIterable { case held, failed, setOut }

    @Test("union default (no choices) keeps everything — nothing lost")
    func unionDefault() {
        let a = GPodderConflictResolution.resolve(local: local, server: server, choices: [:])
        #expect(a.converged == ["a", "b", "c"])
        #expect(a.addToServer == ["a"])          // local-only a → push to server
        #expect(a.subscribeLocally == ["c"])     // server-only c → subscribe locally
        #expect(a.unsubscribeLocally.isEmpty)
        #expect(a.removeFromServer.isEmpty)
    }

    @Test("keep-local for all: local wins")
    func keepLocalAll() {
        let a = GPodderConflictResolution.resolve(
            local: local, server: server, choices: ["a": .keepLocal, "c": .keepLocal])
        #expect(a.converged == ["a", "b"])       // c (server-only) dropped
        #expect(a.addToServer == ["a"])          // push a to server
        #expect(a.removeFromServer == ["c"])     // drop c from server
        #expect(a.subscribeLocally.isEmpty)
        #expect(a.unsubscribeLocally.isEmpty)
    }

    @Test("take-server for all: server wins")
    func takeServerAll() {
        let a = GPodderConflictResolution.resolve(
            local: local, server: server, choices: ["a": .takeServer, "c": .takeServer])
        #expect(a.converged == ["b", "c"])       // a (local-only) dropped
        #expect(a.unsubscribeLocally == ["a"])   // drop a locally
        #expect(a.subscribeLocally == ["c"])     // subscribe c locally
        #expect(a.addToServer.isEmpty)
        #expect(a.removeFromServer.isEmpty)
    }

    @Test("mixed per-feed choices")
    func mixed() {
        // Keep local a (push), drop server c (remove from server).
        let a = GPodderConflictResolution.resolve(
            local: local, server: server, choices: ["a": .keepLocal, "c": .keepLocal])
        #expect(a.converged == ["a", "b"])
        // No conflict feeds beyond a/c → shared b always stays.
        #expect(a.converged.contains("b"))
    }

    // MARK: - The name a feed of the conflict shows

    @Test("a feed with access in its path shows only scheme and host, with or without its raw address")
    func aPrivatePathIsNotShown() {
        let raw = "https://feeds.example.com/podcast/1/private/abc123.rss"
        let feed = PodcastIdentity.normalizeFeedURL(raw)
        for shown in [GPodderConflictResolutionView.shownName(feed: feed, raw: raw, title: nil),
                      GPodderConflictResolutionView.shownName(feed: feed, raw: nil, title: "")] {
            #expect(!shown.contains("private") && !shown.contains("abc123"), "the conflict page shows the access: \(shown)")
        }
        #expect(GPodderConflictResolutionView.shownName(feed: feed, raw: raw, title: nil) == "https://feeds.example.com/…")
    }

    @Test("a title is shown, and an open address stays readable")
    func aTitleAndAnOpenAddress() {
        let raw = "https://feeds.example.com/show.rss"
        let feed = PodcastIdentity.normalizeFeedURL(raw)
        #expect(GPodderConflictResolutionView.shownName(feed: feed, raw: raw, title: "A Show") == "A Show")
        #expect(GPodderConflictResolutionView.shownName(feed: feed, raw: raw, title: nil) == raw)
    }

    /// Before Apply removes subscriptions on this
    /// device, the page asks with their number, from the state loaded anew.
    @Test("the number the question names is what leaves this device, not what leaves the server")
    func theQuestionCountsWhatLeavesHere() {
        let here: Set<String> = ["a", "b", "c", "shared"]
        let there: Set<String> = ["shared", "x", "y"]
        let onlyServer = GPodderConflictResolution.resolve(
            local: here, server: there,
            choices: ["a": .takeServer, "b": .takeServer, "c": .takeServer, "x": .takeServer, "y": .takeServer])
        #expect(GPodderConflictResolution.removedHere(onlyServer) == 3, "three leave this device")
        let onlyHere = GPodderConflictResolution.resolve(
            local: here, server: there,
            choices: ["a": .keepLocal, "b": .keepLocal, "c": .keepLocal, "x": .keepLocal, "y": .keepLocal])
        #expect(GPodderConflictResolution.removedHere(onlyHere) == 0, "removing on the server takes nothing from this device")
    }

    @Test("a choice taken on the old state removes nothing the server has meanwhile")
    func theFreshStateDecides() {
        let choices: [String: GPodderConflictResolution.Choice] = ["a": .takeServer, "b": .takeServer]
        let fresh = GPodderConflictResolution.resolve(local: ["a", "b"], server: ["a"], choices: choices)
        #expect(fresh.unsubscribeLocally == ["b"], "a feed now on the server was removed: \(fresh.unsubscribeLocally)")
        #expect(GPodderConflictResolution.removedHere(fresh) == 1)
    }

    @Test("Apply on the state it loaded asks with the number before subscriptions leave this device, and applies the rest at once")
    @MainActor
    func applyAsksFirst() {
        func load(local: Set<String>, server: Set<String>) -> GPodderSync.ConflictLoad {
            .ready(.init(localNorms: local, serverNorms: server, localRaw: [:], serverRaw: [:]))
        }
        // Two feeds are switched off; the state loaded now has one of them on
        // the server too, so one leaves this device.
        let off = ["a": false, "b": false]
        guard case .asks(let actions, let loaded, removed: let removed) =
                GPodderSync.applyStep(on: load(local: ["a", "b"], server: ["a"]), keep: off) else {
            Issue.record("Apply removes subscriptions here without asking")
            return
        }
        #expect(removed == 1 && actions.unsubscribeLocally == ["b"] && loaded.serverNorms == ["a"])
        // Nothing leaves this device: applied at once, a new feed kept.
        guard case .applies(let kept, _) = GPodderSync.applyStep(on: load(local: ["n"], server: ["c"]), keep: ["c": false]) else {
            Issue.record("Apply asks though nothing leaves this device")
            return
        }
        #expect(kept.addToServer == ["n"] && kept.removeFromServer == ["c"] && kept.unsubscribeLocally.isEmpty)
        let offline = URLError(.notConnectedToInternet)
        guard case .failed(let sentence) = GPodderSync.applyStep(on: .failed(offline), keep: off) else {
            Issue.record("Apply goes on without a state")
            return
        }
        #expect(sentence == ErrorSentence.of(offline))
    }

    /// The page stood open: the server had not known the first feed, the
    /// person switched it off, and meanwhile the server took it in. On the
    /// state the page had the subscription would leave this device. The
    /// second feed is switched off while Apply loads, and that counts.
    @Test("Apply loads the state again and reads the switches after it", .ownStores)
    @MainActor
    func applyLoadsAnew() async throws {
        let server = try await OwnPodcastStore.gpodder()
        defer { server.stop() }
        OwnPodcastStore.signIn(to: server)
        try await OwnPodcastStore.run { subs in
            let feed = "https://anew.example/feed.xml", late = "https://late.example/feed.xml"
            let norm = PodcastIdentity.normalizeFeedURL(feed), lateNorm = PodcastIdentity.normalizeFeedURL(late)
            for url in [feed, late] {
                subs._testFeedFetcher = { _ in .show(OwnPodcastStore.show(url)) }
                let subscribed = await subs.subscribe(urlString: url, notesCloud: false)
                try #require(subscribed)
            }
            let sync = GPodderSync()
            guard case .ready(let page) = await sync.conflictLoad() else {
                Issue.record("the precondition: the page loads")
                return
            }
            try #require(page.localNorms == [norm, lateNorm] && page.serverNorms.isEmpty, "the precondition: both feeds are only here")
            server.reply(OwnPodcastStore.answers(subscriptions: [feed]))
            let asked = server.requests.count
            let step = await sync.applyStep(keep: {
                // The server has answered the load: the second switch is off now.
                server.requests.count > asked ? [norm: false, lateNorm: false] : [norm: false]
            })
            guard case .asks(let actions, let fresh, removed: let removed) = step else {
                Issue.record("Apply does not ask: it read the switches before the load, or loaded nothing")
                return
            }
            #expect(fresh.serverNorms == [norm], "Apply works on the state the page had")
            #expect(actions.unsubscribeLocally == [lateNorm] && removed == 1)
        }
    }

    @Test("the question before Apply names the number in German, one and more", .needsTheSources)
    func theQuestionInGerman() throws {
        #expect(try AnswerSentences.german("%lld subscriptions on this device will be removed.", plural: "other")
                == "%lld Abos auf diesem Gerät werden entfernt.")
        #expect(try AnswerSentences.german("%lld subscriptions on this device will be removed.", plural: "one")
                == "%lld Abo auf diesem Gerät wird entfernt.")
    }

    /// A failed load says its cause: offline is not a refused sign-in, and
    /// neither is a server that does not answer.
    @Test("the resolution page says the cause of a failed load")
    func aFailedLoadSaysItsCause() {
        let offline = URLError(.notConnectedToInternet)
        let refused = URLError(.userAuthenticationRequired)
        #expect(GPodderSync.loadSentence(.failed(offline)) == ErrorSentence.of(offline),
                "an offline device hears that the server cannot be reached")
        #expect(GPodderSync.loadSentence(.failed(refused)) != GPodderSync.loadSentence(.failed(offline)),
                "a refused sign-in says the same as being offline")
        #expect(GPodderSync.loadSentence(.notConfigured) != nil)
    }
}
#endif
