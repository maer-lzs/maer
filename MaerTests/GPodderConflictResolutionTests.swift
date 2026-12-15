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
    /// the same feeds: one root for both sets, so a feed can never be
    /// decided that the page did not show, or shown and then not decided.
    @Test("the page and the apply take the conflicts from one root", .needsTheSources)
    func oneRootForTheConflicts() throws {
        let code = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/Networking/GPodderConflictResolution.swift"),
            encoding: .utf8))
        let resolve = try #require(code.range(of: "static func resolve("), "the precondition: resolve was read")
        let body = code[resolve.upperBound...]
        #expect(body.contains("conflictingFeeds(local: local, server: server)"), "the apply computes its own conflicts")
        #expect(!code.contains("symmetricDifference"), "a second form of the conflict set is back")
        let view = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/Views/GPodderConflictResolutionView.swift"),
            encoding: .utf8))
        #expect(view.contains("GPodderConflictResolution.conflictingFeeds("), "the page computes its own conflicts")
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

    /// The three ways a feed taken from the server does not land here (set
    /// out, held on Audiobookshelf, a failed fetch), each through the sheet
    /// and then three ordinary rounds: the server keeps every feed and gets
    /// no removal from this device. A set out one is said.
    @Test("after resolving, the gpodder server gets no removal for a subscription that did not arrive here")
    @MainActor
    func aFeedThatDidNotLandHereIsNotRemovedFromTheServer() async throws {
        let subs = PodcastSubscriptions.shared
        await subs.ensureLoaded()
        subs._testSetLoaded(true)
        let run = UUID().uuidString.prefix(8)
        let held = "https://resolve-held.example/\(run)/feed.xml"
        let failed = "https://resolve-failed.example/\(run)/feed.xml"
        let setOut = "https://resolve-setout.example/\(run)/feed.xml"
        let keys = [AppStorageKeys.gpodderLastSyncedFeeds, AppStorageKeys.gpodderPendingRemoveLocal,
                    AppStorageKeys.gpodderPendingRemoveServer, AppStorageKeys.gpodderUserRemovedFeeds]
        let kept = keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        let shows = subs.serverShows, read = subs.serverShowsRead, reader = subs.readServerShows
        let notice = subs.serverUnreadNotice
        defer {
            subs.serverShows = shows
            subs.serverShowsRead = read
            subs.readServerShows = reader
            subs._testFeedFetcher = nil
            subs.serverUnreadNotice = notice
            for (key, value) in kept { UserDefaults.standard.set(value, forKey: key) }
        }
        func pass(_ feeds: [String], serverRead: Bool) async throws {
            for key in keys { UserDefaults.standard.removeObject(forKey: key) }
            subs.serverShowsRead = { serverRead }
            subs.serverShows = { [ServerHeldImportTests.serverShow(feedURL: held, title: "Server Show")] }
            subs.readServerShows = {}
            subs._testFeedFetcher = { _ in .failed(.timeout) }
            let raw = Dictionary(uniqueKeysWithValues: feeds.map { (PodcastIdentity.normalizeFeedURL($0), $0) })
            let snapshot = GPodderSync.ConflictSnapshot(localNorms: [], serverNorms: Set(raw.keys), localRaw: [:], serverRaw: raw)
            let actions = GPodderConflictResolution.resolve(local: [], server: Set(raw.keys), choices: [:])
            #expect(actions.subscribeLocally == Set(raw.keys), "the precondition: every feed is taken from the server")
            let error = await GPodderSync.shared.applyConflictResolution(actions, snapshot: snapshot, rest: .runs) { _, _ in }
            #expect(error == nil)
            let synced = Set(UserDefaults.standard.stringArray(forKey: AppStorageKeys.gpodderLastSyncedFeeds) ?? [])
            #expect(synced.isDisjoint(with: raw.keys), "a feed that did not land here counts as synced: \(synced)")
            // Three ordinary rounds: a removal toward the server waits for a
            // second confirming round, so only the third could send one.
            let gpodder = SubscriptionFamilyServerTests.FakeGPodder(Set(feeds))
            for _ in 0..<3 { _ = try await GPodderSync.shared.syncSubscriptions(gpodder) }
            // The shared store may push its own shows up; none of these leaves.
            #expect(Set(feeds).isSubset(of: gpodder.server), "the server lost a feed: \(gpodder.server)")
            #expect(gpodder.uploads.allSatisfy { $0.remove.isEmpty }, "this device sent the server a removal: \(gpodder.uploads)")
            #expect(!subs.shows.contains { feeds.contains($0.feedURL) }, "the precondition: none of them landed here")
        }
        // One feed per pass: two removals in one round would be an
        // implausible mass removal (`removesImplausible`), held by the guard,
        // and the round could not show the removal this witness is about.
        // Held on Audiobookshelf, then a failed fetch: the server was read.
        try await pass([held], serverRead: true)
        try await pass([failed], serverRead: true)
        // Set out: Audiobookshelf could not be read, and the person hears it.
        subs.serverUnreadNotice = false
        try await pass([setOut], serverRead: false)
        #expect(subs.serverUnreadNotice, "a set out subscription was silent")
    }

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

    @Test("Apply loads the state anew and asks with the number before it removes here", .needsTheSources)
    func applyAsksFirst() throws {
        let view = try FetchAnswerTests.squeezedSource("Sources/Views/GPodderConflictResolutionView.swift")
        let apply = try #require(view.range(of: "private func apply() async {"), "the precondition: apply was read")
        let body = String(view[apply.upperBound...])
        let loaded = try #require(body.range(of: "await sync.conflictLoad()"), "Apply does not load anew")
        let resolved = try #require(body.range(of: "GPodderConflictResolution.resolve("))
        #expect(loaded.lowerBound < resolved.lowerBound, "Apply resolves on the state it had")
        #expect(body.contains("GPodderConflictResolution.removedHere("), "Apply does not count what leaves")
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
