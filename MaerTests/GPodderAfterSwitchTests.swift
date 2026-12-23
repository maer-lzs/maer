// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Security
@testable import Maer

/// gpodder after a change of account: its sign-in belongs to the device, so
/// it rests while another account holds the subscriptions. Going on with
/// this account leaves the feeds only on the gpodder server where they are,
/// never in this account and never removed; disconnecting signs the device
/// out and changes nothing on the server. No way takes a feed of the
/// account before into the new one or removes it.
@MainActor
@Suite(.serialized)
struct GPodderAfterSwitchTests {
    private func shelf() -> (RestingShelf, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gpodder-switch-\(UUID().uuidString)")
        return (RestingShelf(directory: folder), folder)
    }

    @Test("the rest: no holder runs, another holder rests, an unreadable holder rests too, with a sentence")
    func theRest() throws {
        let (shelf, folder) = shelf()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(GPodderSync.rest(on: shelf, quietly: true) == .runs)
        try shelf.setHolding(.init(owner: "account-a"), of: PodcastSubscriptions.shelfFamily)
        #expect(GPodderSync.rest(on: shelf, quietly: true) == .runs, "gpodder takes the first holder")
        try shelf.setHolding(.init(owner: "account-b"), of: PodcastSubscriptions.shelfFamily)
        #expect(GPodderSync.rest(on: shelf, quietly: true) == .restsAfterSwitch)
        #expect(GPodderRest.runs.sentence == nil)
        #expect(GPodderRest.restsAfterSwitch.sentence != nil && GPodderRest.ownerUnreadable.sentence != nil)
        let holding = folder.appendingPathComponent(PodcastSubscriptions.shelfFamily, isDirectory: true)
            .appendingPathComponent("holding.json")
        try Data("not json".utf8).write(to: holding)
        #expect(GPodderSync.rest(on: shelf, quietly: true) == .ownerUnreadable)
    }

    @Test("ten ticks over an unreadable shelf give one line, a shelf read again and unreadable again gives the next")
    func anUnreadableShelfWritesOneLinePerState() throws {
        let (shelf, folder) = shelf()
        defer { try? FileManager.default.removeItem(at: folder) }
        GPodderSync.testResetRestLog()
        try shelf.setHolding(.init(owner: "account-a"), of: PodcastSubscriptions.shelfFamily)
        #expect(GPodderSync.rest(on: shelf, quietly: true) == .runs)
        let holding = folder.appendingPathComponent(PodcastSubscriptions.shelfFamily, isDirectory: true)
            .appendingPathComponent("holding.json")
        try Data("not json".utf8).write(to: holding)
        for _ in 0..<10 {
            #expect(GPodderSync.followsTheSubscriptions(on: shelf, quietly: true) == false)
        }
        #expect(GPodderSync.restLog.lines == 1, "one line for ten ticks")
        try shelf.setHolding(.init(owner: "account-a"), of: PodcastSubscriptions.shelfFamily)
        #expect(GPodderSync.rest(on: shelf, quietly: true) == .runs)
        try Data("not json".utf8).write(to: holding)
        #expect(GPodderSync.rest(on: shelf, quietly: true) == .ownerUnreadable)
        #expect(GPodderSync.rest(on: shelf, quietly: true) == .ownerUnreadable)
        #expect(GPodderSync.restLog.lines == 2, "the shelf read again, so its next failure is a new state")
    }

    @Test("the rule of the line: only an unreadable shelf after a different answer")
    func theRestLogRule() {
        var log = GPodderRestLog()
        let answers: [GPodderRest] = [.runs, .restsAfterSwitch, .ownerUnreadable, .ownerUnreadable, .restsAfterSwitch, .ownerUnreadable]
        let due = answers.map { log.due($0) }
        #expect(due == [false, false, true, false, false, true])
        #expect(log.lines == 2)
    }

    @Test("gpodder sees the left-behind feeds in neither direction until this device subscribes to one itself")
    func theLeftFeedsAreUnseen() {
        let server = ["a": "https://a.example/feed", "s": "https://s.example/feed"]
        let left = GPodderVisibleSubscriptions.leftOnServer(server: Set(server.keys), local: ["s", "b"])
        #expect(left == ["a"])
        #expect(GPodderVisibleSubscriptions.visibleServerURLs(server, premiumOptIn: true, leftOnServer: left,
                                                              reason: GPodderVisibleSubscriptions.home()).keys.sorted() == ["s"])
        #expect(GPodderVisibleSubscriptions.withoutLeftOnServer(server, left).keys.sorted() == ["s"])
        #expect(GPodderVisibleSubscriptions.stillLeft(left, local: ["s", "a"]).isEmpty,
                "a left feed this device subscribes itself stays hidden and would read as removed")
    }

    @Test("the conflict sheet sees the server like the round: without left-behind feeds and, without opt-in, without token feeds")
    func theConflictSheetSeesTheServerLikeTheRound() {
        let token = "https://premium.example/feed?auth=SECRETTOKEN1234567890"
        let plain = "https://plain.example/feed", left = "https://left.example/feed"
        let leftNorm = PodcastIdentity.normalizeFeedURL(left)
        let tokenNorm = PodcastIdentity.normalizeFeedURL(token)
        let off = GPodderSync.conflictSnapshot(serverURLs: [token, plain, left], localRaw: [:],
                                               premiumOptIn: false, leftOnServer: [leftNorm],
                                               reason: GPodderVisibleSubscriptions.home())
        let seenOff = off.serverNorms
        #expect(seenOff == [PodcastIdentity.normalizeFeedURL(plain)], "without the opt-in: \(seenOff)")
        let on = GPodderSync.conflictSnapshot(serverURLs: [token, plain, left], localRaw: [:],
                                              premiumOptIn: true, leftOnServer: [leftNorm],
                                              reason: GPodderVisibleSubscriptions.home())
        let seenOn = on.serverNorms
        #expect(seenOn.contains(tokenNorm) && !seenOn.contains(leftNorm), "with the opt-in: \(seenOn)")
    }

    /// Going on with this account writes the holder before the keys: when
    /// the holder cannot be written, nothing of the account before changes,
    /// so its return goes on with its own state.
    @Test("Going on when the holder cannot be written: no key changes", .ownStores)
    func aFailedHolderChangesNoKey() async throws {
        let (shelf, folder) = shelf()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        AppStorageKeys.set(["kept"], for: AppStorageKeys.gpodderLastSyncedFeeds)
        AppStorageKeys.set(["keptLeft"], for: AppStorageKeys.gpodderLeftOnServer)
        AppStorageKeys.set(["pending"], for: AppStorageKeys.gpodderPendingRemoveLocal)
        try shelf.setHolding(.init(owner: "account-b"), of: PodcastSubscriptions.shelfFamily)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let error = try await OwnPodcastStore.run { _ in
            GPodderSync().continueWithThisAccount(serverURLs: ["https://only-on-server.example/feed"], shelf: shelf)
        }
        #expect(error != nil, "the precondition: the holder could not be written")
        let synced = AppStorageKeys.stringArray(AppStorageKeys.gpodderLastSyncedFeeds)
        let leftList = AppStorageKeys.stringArray(AppStorageKeys.gpodderLeftOnServer)
        let pending = AppStorageKeys.stringArray(AppStorageKeys.gpodderPendingRemoveLocal)
        #expect(synced == ["kept"], "the state of the account before changed: \(String(describing: synced))")
        #expect(leftList == ["keptLeft"], "the left feeds changed: \(String(describing: leftList))")
        #expect(pending == ["pending"], "the pending removals went: \(String(describing: pending))")
    }

    @Test("going on with a password the keychain did not take: its sentence comes back and nothing goes to the server; once the password is kept the server is asked",
          .ownStores)
    func aPasswordNotKeptHoldsTheWayOn() async throws {
        let keychain = try #require(OwnStores.current).keychain
        let server = try await LoopbackServer.start { _ in .answer(.status(401)) }
        defer { server.stop() }
        AppStorageKeys.gpodderServerURLValue = server.url().absoluteString
        AppStorageKeys.gpodderUsernameValue = "anna"
        AppStorageKeys.setGpodderPassword("gp-value-1")
        #expect(AppStorageKeys.gpodderDeviceIdValue != nil, "the precondition: nothing but the password can hold the way on")
        keychain.refuseWrites()
        #expect(!AppStorageKeys.setGpodderPassword("gp-value-2"), "the precondition: the keychain refuses")
        let held = await GPodderSync().continueWithThisAccount()
        #expect(held == ErrorSentence.notStored(status: errSecInteractionNotAllowed), "\(held ?? "it went on")")
        #expect(server.requests.isEmpty, "the server was asked with the password from before")

        keychain.refuseWrites(errSecSuccess)
        #expect(AppStorageKeys.setGpodderPassword("gp-value-2"))
        let refused = await GPodderSync().continueWithThisAccount()
        #expect(refused != nil, "the server's refusal says nothing")
        #expect(!server.requests.isEmpty, "a password that is kept asks nothing")
    }

    /// The two owners: A's feed stands on the gpodder server, B holds the
    /// subscriptions on this device. Every way after the switch.
    @Test("after the switch: A's feed stays on the gpodder server and never appears for B, by no way; B's feed goes to the server",
          .ownStores)
    func noWayTakesTheFeedOfTheAccountBefore() async throws {
        try await OwnPodcastStore.run { subs in try await afterTheSwitch(subs) }
    }

    private func afterTheSwitch(_ subs: PodcastSubscriptions) async throws {
        let aFeed = "https://switch-a.example/feed.xml"
        let bFeed = "https://switch-b.example/feed.xml"
        let shared = "https://switch-s.example/feed.xml"
        let aNorm = PodcastIdentity.normalizeFeedURL(aFeed)
        let (shelf, folder) = shelf()
        defer { try? FileManager.default.removeItem(at: folder) }
        subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString)) }
        for feed in [bFeed, shared] {
            _ = await subs.subscribeUnlessOnServer(urlString: feed, notesCloud: false, isSingleUserAct: false)
        }
        #expect(Set(subs.shows.map(\.feedURL)) == [bFeed, shared], "the precondition: B's subscriptions stand here")
        try shelf.setHolding(.init(owner: "account-a"), of: GPodderSync.shelfFamily)
        try shelf.setHolding(.init(owner: "account-b"), of: PodcastSubscriptions.shelfFamily)
        let gpodder = SubscriptionFamilyServerTests.FakeGPodder([aFeed, shared])
        let sync = GPodderSync()
        #expect(GPodderSync.rest(on: shelf, quietly: true) == .restsAfterSwitch, "the precondition: gpodder rests")

        // The conflict path in the rest: nothing taken, nothing removed.
        let raw = [aNorm: aFeed]
        let snapshot = GPodderSync.ConflictSnapshot(localNorms: [], serverNorms: [aNorm], localRaw: [:], serverRaw: raw)
        let take = GPodderConflictResolution.resolve(local: [], server: [aNorm], choices: [:])
        #expect(take.subscribeLocally == [aNorm], "the precondition: the resolution would take A's feed")
        var uploads = 0
        let said = await sync.applyConflictResolution(take, snapshot: snapshot,
                                                      rest: GPodderSync.rest(on: shelf, quietly: true)) { _, _ in uploads += 1 }
        #expect(said == GPodderRest.restsAfterSwitch.sentence, "the conflict path in the rest did not say so")
        #expect(uploads == 0)
        #expect(!subs.shows.contains { $0.feedURL == aFeed }, "the conflict path took A's feed into B's subscriptions")

        // Going on with this account: A's feed is left, gpodder follows B.
        #expect(sync.continueWithThisAccount(serverURLs: Array(gpodder.server), shelf: shelf) == nil)
        #expect(GPodderSync.rest(on: shelf, quietly: true) == .runs, "gpodder does not follow B after going on")
        #expect(Set(AppStorageKeys.stringArray(AppStorageKeys.gpodderLeftOnServer) ?? []) == [aNorm])

        // Two rounds: B's feed goes up, A's stays on the server, never here.
        _ = try await sync.syncSubscriptions(gpodder)
        _ = try await sync.syncSubscriptions(gpodder)
        #expect(gpodder.server == [aFeed, bFeed, shared], "B's feed goes to the gpodder server, A's stays")
        #expect(!gpodder.uploads.contains { $0.remove.contains(aFeed) })
        #expect(!subs.shows.contains { $0.feedURL == aFeed }, "A's feed came into B's subscriptions")

        // B subscribes that feed himself later: it is shared, not removed.
        _ = await subs.subscribeUnlessOnServer(urlString: aFeed, notesCloud: false, isSingleUserAct: false)
        _ = try await sync.syncSubscriptions(gpodder)
        _ = try await sync.syncSubscriptions(gpodder)
        #expect(subs.shows.contains { $0.feedURL == aFeed }, "B's own subscription of the left feed was removed")
        #expect(gpodder.server.contains(aFeed))
        #expect(AppStorageKeys.stringArray(AppStorageKeys.gpodderLeftOnServer)?.contains(aNorm) != true)
    }

    @Test("disconnecting gpodder signs this device out, nothing changes on the server, and gpodder no longer rests afterwards",
          .ownStores)
    func disconnectSignsTheDeviceOut() throws {
        let (shelf, folder) = shelf()
        defer { try? FileManager.default.removeItem(at: folder) }
        AppStorageKeys.gpodderServerURLValue = "https://gpodder.example"
        AppStorageKeys.gpodderUsernameValue = "someone"
        AppStorageKeys.setGpodderPassword("gp-value-7")
        #expect(AppStorageKeys.gpodderStoredPassword != nil, "the precondition: signed in")
        AppStorageKeys.set(["x"], for: AppStorageKeys.gpodderLastSyncedFeeds)
        AppStorageKeys.set(["y"], for: AppStorageKeys.gpodderLeftOnServer)
        try shelf.setHolding(.init(owner: "account-a"), of: GPodderSync.shelfFamily)
        try shelf.setHolding(.init(owner: "account-b"), of: PodcastSubscriptions.shelfFamily)
        #expect(GPodderSync.rest(on: shelf, quietly: true) == .restsAfterSwitch, "the precondition: gpodder rests")
        GPodderSync().disconnect(shelf: shelf)
        #expect(AppStorageKeys.gpodderServerURLValue.isEmpty && AppStorageKeys.gpodderUsernameValue.isEmpty)
        #expect(AppStorageKeys.gpodderStoredPassword == nil)
        #expect(AppStorageKeys.stringArray(AppStorageKeys.gpodderLastSyncedFeeds) == nil)
        #expect(AppStorageKeys.stringArray(AppStorageKeys.gpodderLeftOnServer) == nil)
        #expect(GPodderSync.rest(on: shelf, quietly: true) == .runs)
    }
}
#endif
