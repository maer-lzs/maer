// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Security
import os
@testable import Maer

/// A service's key the keychain did not take. Nothing held means nothing
/// held: the hold says so, a sign-in stops before its password, a
/// handshake does not open, the acceptance of a new key does not carry the
/// account over, and the status line of the sync says the sentence until a
/// way goes through.
@MainActor
@Suite(.ownStores)
struct ServiceKeyPinHoldTests {
    /// The keychain refuses the add, as a locked device does.
    nonisolated private static let refuse: @Sendable (CFDictionary) -> OSStatus = { _ in errSecInteractionNotAllowed }
    private static let refused = Int(errSecInteractionNotAllowed)

    private func freshHost() -> URL {
        URL(string: "https://\(UUID().uuidString.lowercased()).test")!
    }

    // MARK: - The hold

    @Test("a hold the keychain refuses says false, and no key is held; so does an empty one and one without an account")
    func aRefusedHoldSaysSo() throws {
        let host = freshHost()
        #expect(!ServiceKeyPin.hold("AAAA-BBBB", for: host, adding: Self.refuse))
        #expect(ServiceKeyPin.read(for: host) == .none, "nothing was held")
        #expect(ServiceKeyPin.failedStatus(for: host) == errSecInteractionNotAllowed, "the status is kept for the sentence")
        #expect(!ServiceKeyPin.hold("", for: host), "an empty fingerprint holds nothing")
        #expect(!ServiceKeyPin.hold("AAAA-BBBB", for: URL(fileURLWithPath: "/tmp/nothing")), "no host, no account, nothing held")
        #expect(ServiceKeyPin.hold("AAAA-BBBB", for: host), "the same hold the keychain takes says so")
        #expect(ServiceKeyPin.failedStatus(for: host) == nil)
    }

    // MARK: - The sign-in

    @Test("a sign-in whose key the keychain refuses stops at the meeting: no salt, no token, the status in its result")
    func theSignInStopsBeforeThePassword() async throws {
        let host = freshHost()
        let transport = MaerSyncCarrierTests.FakeTransport()
        let outcome = await MaerSyncSignIn.perform(address: host.absoluteString, owner: "owner-a", password: "s",
                                                   device: "dev-a", transport: transport, pinAdding: Self.refuse)
        #expect(outcome == .keyPinNotStored(status: errSecInteractionNotAllowed))
        #expect(transport.keyRequests == 1, "the key was met")
        #expect(transport.saltRequests == 0, "nothing of the password was asked for")
        #expect(transport.tokenRequests == 0, "no token was asked for")
        #expect(ServiceKeyPin.read(for: host) == .none)
    }

    @Test("a change of password stops at the same meeting")
    func theChangeStopsToo() async throws {
        let host = freshHost()
        let transport = MaerSyncCarrierTests.FakeTransport()
        let outcome = await MaerSyncSignIn.changePassword(address: host.absoluteString, owner: "owner-a",
                                                          current: "old-password-1", new: "new-password-22",
                                                          repeated: "new-password-22", device: "dev-a",
                                                          transport: transport, pinAdding: Self.refuse)
        #expect(outcome == .keyPinNotStored(status: errSecInteractionNotAllowed))
        #expect(transport.saltRequests == 0)
        #expect(transport.tokenRequests == 0)
    }

    // MARK: - The acceptance

    @Test("accepting a new key the keychain refuses says false and leaves the held key")
    func theAcceptanceSaysSo() throws {
        let host = freshHost()
        #expect(ServiceKeyPin.hold("AAAA-BBBB", for: host))
        #expect(!MaerSyncSignIn.acceptKey("CCCC-DDDD", forAddress: host.absoluteString, pinAdding: Self.refuse))
        #expect(ServiceKeyPin.read(for: host).held == "AAAA-BBBB", "the held key stays")
        #expect(!MaerSyncSignIn.acceptKey("CCCC-DDDD", forAddress: ""), "an acceptance without an address says it is held")
    }

    /// The app's session reads this case's access; before the case ends it
    /// reads again without one.
    @Test("an acceptance the keychain refuses leaves the session as it is and has a status for the page's sentence")
    func theAcceptanceCarriesOnlyAfterAHold() throws {
        let session = MaerSyncCarriers.session
        defer {
            KeychainStore.delete(forKey: KeychainKey.maerSyncToken)
            session.reloadAccess()
        }
        let base = try #require(URL(string: "https://sync.example.test"))
        #expect(ServiceKeyPin.hold("AAAA-BBBB", for: base))
        AppStorageKeys.maerSyncURLValue = base.absoluteString
        AppStorageKeys.maerSyncOwnerValue = "probe"
        AppStorageKeys.setMaerSyncToken("token-one")
        session.reloadAccess()
        try #require(session.access == MaerSyncAccess(baseURL: base, token: "token-one"), "the precondition: the session is signed in")

        // A session that read its access again would now hold the second one.
        AppStorageKeys.setMaerSyncToken("token-two")
        #expect(!MaerSyncSignIn.acceptKey("CCCC-DDDD", forAddress: base.absoluteString, pinAdding: Self.refuse))
        #expect(session.access == MaerSyncAccess(baseURL: base, token: "token-one"), "a key nobody holds let the session go on")
        #expect(MaerSyncSignIn.keyNotStoredStatus(forAddress: base.absoluteString) == errSecInteractionNotAllowed)
    }

    // MARK: - The tunnel

    @Test("a handshake whose first key the keychain refuses throws with the status and opens nothing")
    func theHandshakeDoesNotOpen() async throws {
        let base = freshHost()
        let service = MaerSyncTunnelTests.FakeService()
        let tunnel = MaerSyncTunnel(base: base, wire: { request in try await service.answer(request) },
                                    pinAdding: Self.refuse)
        await #expect(throws: MaerSyncFailure.keyPinNotStored(status: errSecInteractionNotAllowed)) {
            try await tunnel.exchange(method: "GET", target: "/v1/doc/stands", headers: [:], body: Data())
        }
        #expect(await service.handshakes == 0, "no handshake went out against a key never held")
        #expect(ServiceKeyPin.read(for: base) == .none)
    }

    @Test("guard: a first key the keychain takes opens as before, and a held key goes on without a hold")
    func aHeldKeyOpens() async throws {
        let base = freshHost()
        let service = MaerSyncTunnelTests.FakeService()
        await service.set { _, _, _ in (200, ["ETag": "1"], Data()) }
        let adds = Counter()
        let counting: @Sendable (CFDictionary) -> OSStatus = { item in adds.bump(); return KeychainCalls.current.add(item) }
        let first = MaerSyncTunnel(base: base, wire: { request in try await service.answer(request) }, pinAdding: counting)
        _ = try await first.exchange(method: "GET", target: "/v1/doc/stands", headers: [:], body: Data())
        #expect(ServiceKeyPin.read(for: base).held == (await service.fingerprint), "the first meeting held the key")
        #expect(adds.value == 1)
        let again = MaerSyncTunnel(base: base, wire: { request in try await service.answer(request) }, pinAdding: counting)
        _ = try await again.exchange(method: "GET", target: "/v1/doc/stands", headers: [:], body: Data())
        #expect(adds.value == 1, "the same key went on without a hold")
        #expect(await service.handshakes == 2)
    }

    /// Unchecked because the count is written and read under its own lock.
    nonisolated final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func bump() { lock.withLock { count += 1 } }
    }

    // MARK: - The status line

    @Test("the status line says the key not stored with its status, below every halt and above a failing way")
    func theStatusLine() {
        let notStored = MaerSyncKeyNotStored(status: Self.refused)
        #expect(MaerSyncStanding.standing(syncAcrossDevices: true, signedIn: true, keyNotStored: notStored)
                == .keyNotStored(status: Self.refused))
        #expect(MaerSyncStanding.standing(syncAcrossDevices: false, signedIn: true, keyNotStored: notStored) == .switchedOff)
        #expect(MaerSyncStanding.standing(syncAcrossDevices: true, signedIn: true, tokenRefused: true, keyNotStored: notStored)
                == .tokenRefused)
        #expect(MaerSyncStanding.standing(syncAcrossDevices: true, signedIn: true, keyChangeOpen: true, keyNotStored: notStored)
                == .keyChangeOpen)
        #expect(MaerSyncStanding.standing(syncAcrossDevices: true, signedIn: false, keyNotStored: notStored) == .notInUse)
        var failing = MaerSyncFailing()
        for minute in 0..<5 {
            failing.record(.status(500), on: "stands", at: Date(timeIntervalSince1970: Double(minute) * 3_600))
        }
        #expect(MaerSyncStanding.standing(syncAcrossDevices: true, signedIn: true, keyNotStored: notStored, failing: failing)
                == .keyNotStored(status: Self.refused))
        #expect(MaerSyncStanding.footer(standing: .keyNotStored(status: Self.refused), signedIn: true) == .serviceStands)

        let line = SourceMapSyncLine.of(.keyNotStored(status: Self.refused), host: "sync.example.test")
        #expect(line.text == ErrorSentence.keyNotStored(status: Self.refused))
        #expect(!line.connected)
        #expect(ErrorSentence.keyNotStored(status: Self.refused).hasSuffix("(\(Self.refused))"))
    }

    @Test("a round whose handshake the keychain refuses says it, keeps running, and the line ends when a way goes through")
    func theRoundsSayIt() async {
        let name = "maer-sync-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = MaerSyncCarrierTests.FakeTransport()
        let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { access }, deviceId: { "dev-a" }, defaults: defaults)
        let carrier = MaerSyncStandCarrier(session: session)
        transport.keyNotStored = errSecInteractionNotAllowed
        carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        #expect(session.keyNotStored == MaerSyncKeyNotStored(status: Self.refused))
        #expect(!session.halted, "not a halt: nothing waits for a person")
        let asked = transport.requests
        await carrier.refresh(by: "tick")
        #expect(transport.requests > asked, "the rounds keep asking")

        transport.keyNotStored = nil
        await carrier.refresh(by: "held")
        #expect(session.keyNotStored == nil, "the line ends when a way goes through")
    }

    /// A session over the fake transport at one address.
    private func pinnedSession(_ body: (MaerSyncSession, MaerSyncStandCarrier, MaerSyncCarrierTests.FakeTransport, URL) async -> Void) async {
        let name = "maer-sync-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let base = URL(string: "https://pin-\(UUID().uuidString).example.test")!
        let transport = MaerSyncCarrierTests.FakeTransport()
        let access = MaerSyncAccess(baseURL: base, token: "a-token")
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { access }, deviceId: { "dev-a" }, defaults: defaults)
        await body(session, MaerSyncStandCarrier(session: session), transport, base)
    }

    @Test("the line of a key not stored ends once the keychain holds the key, also when the next request fails")
    func theLineFollowsTheKeychain() async {
        await pinnedSession { session, carrier, transport, base in
            #expect(!ServiceKeyPin.hold("held-key", for: base, adding: { _ in errSecInteractionNotAllowed }))
            transport.keyNotStored = errSecInteractionNotAllowed
            carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
            await carrier.refresh(by: "witness")
            #expect(session.keyNotStored == MaerSyncKeyNotStored(status: Self.refused), "the precondition: the line stands")
            // A later handshake holds the key, and the request after it fails.
            #expect(ServiceKeyPin.hold("held-key", for: base))
            transport.keyNotStored = nil
            transport.failStatus = 500
            // A way counts as failing after the same status three times.
            for round in 0..<MaerSyncFailing.repeats { await carrier.refresh(by: "held \(round)") }
            #expect(session.keyNotStored == nil, "the line stayed over a key the keychain holds")
            #expect(session.failing.failing != nil, "the failing request is not what the page shows")
        }
    }

    @Test("while the keychain keeps the failure, another failing request leaves the line of a key not stored")
    func theLineStaysWhileTheKeychainRefuses() async {
        await pinnedSession { session, carrier, transport, base in
            #expect(!ServiceKeyPin.hold("held-key", for: base, adding: { _ in errSecInteractionNotAllowed }))
            transport.keyNotStored = errSecInteractionNotAllowed
            carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
            await carrier.refresh(by: "witness")
            transport.keyNotStored = nil
            transport.failStatus = 500
            await carrier.refresh(by: "still refused")
            #expect(session.keyNotStored == MaerSyncKeyNotStored(status: Self.refused), "the line went while the key is not held")
        }
    }

    // MARK: - The stock under a new key

    private final class QuietStands: StandCarrier {
        var name: String { "quiet" }
        func stands() -> [String: [Double]] { [:] }
        func write(upserts: [String: [Double]], removing: Set<String>, by caller: String) {}
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        func refresh(by caller: String) async {}
        var hasRoomLimit: Bool { false }
        var pullSeconds: Double { 60 }
        var sendCadenceSeconds: Double { 60 }
    }
    private final class QuietLists: PlaylistCarrier {
        var name: String { "quiet" }
        func held() -> MaerPlaylistMerge.Snapshot { .init() }
        func store(_ snapshot: MaerPlaylistMerge.Snapshot) {}
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        func refresh(by caller: String) async {}
    }
    private final class QuietStats: StatsCarrier {
        var name: String { "quiet" }
        func publish(_ pot: ListeningStatsData, deviceId: String, by caller: String) {}
        func pots() -> [String: ListeningStatsData] { [:] }
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        func refresh(by caller: String) async {}
        var hasRoomLimit: Bool { false }
        var hasDeliveredFirst: Bool { true }
    }

    /// A fingerprint no other case holds: a key held for another address is
    /// another service.
    private func freshKey() -> String { "KEY-\(UUID().uuidString)" }

    /// Every family on the shelf, with something of its own, over both ways
    /// a person accepts the key: on the page of a device signed in, and
    /// with a sign-in, which holds the key at the meeting and reads the
    /// access again.
    @Test("a new key accepted for the same account: every family keeps its stock, none is laid aside, a pass under way goes on; another account is another",
          arguments: [true, false], [true, false])
    func aNewKeyKeepsEveryStock(withSignIn: Bool, syncOn: Bool) async throws {
        let session = MaerSyncCarriers.session
        // The app's register writes the owner into the host's settings.
        let ownerBefore = UserDefaults.standard.object(forKey: StockOwner.key)
        defer {
            UserDefaults.standard.set(ownerBefore, forKey: StockOwner.key)
            KeychainStore.delete(forKey: KeychainKey.maerSyncToken)
            session.reloadAccess()
        }
        AppStorageKeys.set(syncOn, for: AppStorageKeys.podcastICloudSync)
        let base = freshHost(), held = freshKey(), renewed = freshKey()
        #expect(ServiceKeyPin.hold(held, for: base))
        AppStorageKeys.maerSyncURLValue = base.absoluteString
        AppStorageKeys.maerSyncOwnerValue = "anna"
        AppStorageKeys.setMaerSyncToken("a-token")
        session.reloadAccess()
        let account = try #require(AccessFollowers.identity, "the precondition: signed in")
        let carrierAccount = session.carrierAccount

        let folder = try OwnFolder()
        defer { folder.remove() }
        let database = folder.database(), defaults = AppStorageKeys.store
        let shelf = try #require(database.restingShelf)
        let now: () -> String? = { AccessFollowers.identity }
        let subs = PodcastSubscriptions(fileURL: folder.file("podcast_subscriptions.json"), database: database,
                                        defaults: defaults, isTheApp: false)
        await subs.ensureLoaded()
        subs.serverShows = { [] }
        subs.serverShowsRead = { true }
        subs.serverShowsWhole = { true }
        let choices = UserChoiceCloudSync(defaults: defaults, cloud: UserChoiceFakeCloud(), syncEnabled: { syncOn },
                                          identity: now, shelf: shelf, idFormSettled: { true })
        choices.sourcesAdopted = {}
        choices.subscriptionsFollow = { subs.follow(owner: $0, previous: $1) }
        let keychain = FeedAuthOwnerTests.Keychain(defaults: defaults, feed: nil, code: nil)
        keychain.signIn("a-feed", user: "anna", at: 1000)
        let history = ListenHistory(database: database, identity: now)
        let lists = MaerPlaylists(database: database, defaults: defaults)
        let notices = PlaybackNotices(ablage: Ablage(directory: folder.file("documents")), shelf: shelf, identity: now)
        let stands = PodcastCloudSync(carrier: QuietStands(), defaults: defaults, identity: now, shelf: shelf, standsMarked: { _ in false })
        let families: [any AccessFollower] = [
            choices, history, PodcastListenLog(database: database, identity: now), notices,
            MaerPlaylistCloudSync(carrier: QuietLists(), playlists: lists, identity: now,
                                  idFormSettled: { true }, syncEnabled: { syncOn }),
            ListeningStatsStore(carrier: QuietStats(), database: database,
                                history: ListeningStatsSyncTests.RecordingHistory(), identity: now, shelf: shelf),
            stands,
            FeedAuthSync(syncEnabled: { syncOn }, keys: keychain.keys, identity: now, shelf: shelf),
        ]
        let names = ["choices", "subscriptions", "listen-history", "listen-log", "playback-notices", "playlists",
                     "stats", "stands", "feedAuth"]
        // gpodder asks the subscriptions and the stands of this case: the
        // app's follow whichever account an earlier case signed in.
        @MainActor func gpodderRest() -> GPodderRest {
            OwnSubscriptionStore.$current.withValue(subs) { GPodderSync.rest(on: shelf, quietly: true, stands: stands) }
        }
        for family in families { family.followOwner(previous: nil) }
        for name in names { #expect(try shelf.holding(of: name)?.owner == account, "the precondition: \(name) has its holder") }
        #expect(gpodderRest() == .runs, "the precondition: gpodder runs for the holder")
        history.noteHeard(id: "sub:song:a", family: .music, title: "A", subtitle: "X", at: 1_700_000_000_000)
        notices.show(.saved, title: "said")
        _ = lists.create(name: "evening")
        ListeningStore.store("rss:a:1", entry: [60, 1_000, 600], in: defaults)
        defaults.set("title", forKey: "librarySortOption")
        choices.noteScalar(key: "librarySortOption", value: "title")
        let stamp = choices.localStamps()?["librarySortOption"]
        try #require(stamp != nil, "the precondition: the choice is dated")

        let gate = BulkImportTests.Gate()
        var asked = 0
        subs._testFeedFetcher = { url in
            asked += 1
            await gate.pass()
            return .show(OwnSubscriptions.show(url, title: "Moor"))
        }
        let adopting = subs.adoptCloudSubscriptions(added: [("https://feeds.example/moor.xml", 1000)], removed: [])
        await eventually("the feed is asked") { asked == 1 }

        if withSignIn {
            // The app's session keeps the settings of the case that built it
            // first; whether a reload knows the account again is asked at one
            // over the settings of this case.
            let own = MaerSyncSession(transport: MaerSyncCarrierTests.FakeTransport(), announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { MaerSyncAccess.stored() }, identity: { MaerSyncIdentity.stored() },
                                      deviceId: { "dev-a" }, defaults: defaults)
            #expect(ServiceKeyPin.hold(renewed, for: base))
            own.reloadAccess()
            #expect(own.identity?.service == renewed, "the precondition: the session goes on under the new key")
            #expect(own.carrierAccount == carrierAccount, "the carriers of the account would write nothing more")
            session.reloadAccess()
        } else {
            #expect(MaerSyncSignIn.acceptKey(renewed, forAddress: base.absoluteString))
            #expect(session.carrierAccount == carrierAccount, "the carriers of the account would write nothing more")
        }
        #expect(session.identity?.service == renewed, "the precondition: the session goes on under the new key")
        #expect(AccessFollowers.identity == account, "the same account got another name")
        for family in families { family.followOwner(previous: account) }
        choices.reconcile()
        for name in names {
            #expect(try shelf.holding(of: name)?.owner == account, "\(name) changed hands")
            #expect(try shelf.owners(of: name).isEmpty, "\(name) was laid aside")
        }
        #expect(gpodderRest() == .runs, "gpodder rests as after a change of account")
        #expect(history.history(.music).map(\.id) == ["sub:song:a"], "what was heard is out of sight")
        #expect(notices.log.compactMap(\.title) == ["said"], "a notice is out of sight")
        #expect(lists.playlists.map(\.name) == ["evening"], "a playlist is out of sight")
        #expect(ListeningStore.backup("rss:a:1", in: defaults)?.first == 60, "a stand is out of sight")
        #expect(defaults.string(forKey: "librarySortOption") == "title", "a choice is out of sight")
        #expect(choices.localStamps()?["librarySortOption"] == stamp, "a choice lost its date")
        #expect(keychain.live["a-feed"]?.credentials.user == "anna", "a sign-in of a feed is out of sight")
        gate.open()
        await adopting.value
        #expect(subs.shows.map(\.title) == ["Moor"], "the pass under way ended at the new key")

        for other in [MaerSyncIdentity(service: renewed, owner: "bert"), MaerSyncIdentity(service: "EEEE-FFFF", owner: "anna")] {
            #expect(StockService.name(of: other, in: defaults, shelf: .absent) != account, "\(other) took the stock of another account")
        }
        await subs.awaitPendingWrites()
        await history.awaitPendingWrites()
        await notices.awaitPendingSave()
    }

    @Test("a sign-in that accepts the new key keeps the name of the service's stocks, for each of its accounts; without the acceptance nothing changes")
    func aSignInWithANewKeyKeepsTheName() async throws {
        let host = freshHost(), defaults = AppStorageKeys.store
        let held = freshKey()
        #expect(ServiceKeyPin.hold(held, for: host))
        let transport = MaerSyncCarrierTests.FakeTransport()
        transport.serviceKeyBytes = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
        let offered = try #require(ServiceKeyFingerprint.written(for: transport.serviceKeyBytes))
        func name(_ service: String, _ owner: String) -> String? {
            StockService.name(of: .init(service: service, owner: owner), in: defaults, shelf: .absent)
        }
        _ = await MaerSyncSignIn.perform(address: host.absoluteString, owner: "anna", password: "s", device: "dev-a", transport: transport)
        #expect(name(offered, "anna") == MaerSyncIdentity(service: offered, owner: "anna").scope, "a key nobody accepted took the name")
        _ = await MaerSyncSignIn.perform(address: host.absoluteString, owner: "anna", password: "s", acceptingKey: offered,
                                         device: "dev-a", transport: transport)
        try #require(ServiceKeyPin.read(for: host).held == offered, "the precondition: the new key is held")
        for owner in ["anna", "bert"] { #expect(name(offered, owner) == name(held, owner), "\(owner)") }
        #expect(name(offered, "anna") != name(offered, "bert"))
        // The same service met under another address is the same account.
        #expect(ServiceKeyPin.hold(offered, for: freshHost()))
        #expect(name(offered, "anna") == name(held, "anna"))
    }

    @Test("the first key of a device known by its address keeps the name of its stock; one without a stock there is named by the key")
    func theFirstKeyKeepsTheName() {
        let host = freshHost(), defaults = AppStorageKeys.store, first = freshKey(), other = freshKey()
        AppStorageKeys.maerSyncOwnerValue = "anna"
        let byAddress = MaerSyncIdentity(service: "address:\(host.absoluteString)", owner: "anna").scope
        StockOwner.setOwner(byAddress, in: defaults, shelf: .absent)
        #expect(ServiceKeyPin.hold(first, for: host))
        #expect(StockService.name(of: .init(service: first, owner: "anna"), in: defaults, shelf: .absent) == byAddress)
        #expect(ServiceKeyPin.hold(other, for: freshHost()))
        #expect(StockService.name(of: .init(service: other, owner: "anna"), in: defaults, shelf: .absent)
                    == MaerSyncIdentity(service: other, owner: "anna").scope)
    }

    @Test("a key this device holds for another address is another service: accepted here, it takes no name from the accounts there")
    func aKeyOfAnotherAddressStaysApart() {
        let defaults = AppStorageKeys.store, host = freshHost(), other = freshKey()
        AppStorageKeys.maerSyncOwnerValue = "anna"
        #expect(ServiceKeyPin.hold(freshKey(), for: host))
        #expect(ServiceKeyPin.hold(other, for: freshHost()))
        #expect(ServiceKeyPin.hold(other, for: host), "the person's answer is refused")
        for owner in ["anna", "bert"] {
            let identity = MaerSyncIdentity(service: other, owner: owner)
            #expect(StockService.name(of: identity, in: defaults, shelf: .absent) == identity.scope, "\(owner) got another name")
        }
    }

    @Test("a damaged value of the names is not read, never signed out: the session waits and names nobody else, and goes on once it reads")
    func aDamagedValueWaits() throws {
        let defaults = AppStorageKeys.store, base = freshHost()
        #expect(ServiceKeyPin.hold(freshKey(), for: base))
        AppStorageKeys.maerSyncURLValue = base.absoluteString
        AppStorageKeys.maerSyncOwnerValue = "anna"
        AppStorageKeys.setMaerSyncToken("a-token")
        defer { KeychainStore.delete(forKey: KeychainKey.maerSyncToken) }
        let anna = try #require(MaerSyncIdentity.stored(), "the precondition: signed in")
        let session = MaerSyncSession(transport: MaerSyncCarrierTests.FakeTransport(), announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { Self.service }, identity: { MaerSyncIdentity.stored() },
                                      accessUnknown: { MaerSyncIdentity.readStored() == .unknown },
                                      deviceId: { "dev-a" }, defaults: defaults)
        try #require(session.identity == anna && session.access != nil)
        defaults.set("{", forKey: StockService.key)
        AppStorageKeys.maerSyncOwnerValue = "bert"
        session.reloadAccess()
        #expect(session.accessUnknown && session.access == nil, "the session runs for an account whose stock has no name")
        #expect(session.identity == anna, "the families were told another account")
        defaults.removeObject(forKey: StockService.key)
        #expect(session.rereadIfUnknown())
        #expect(session.identity?.owner == "bert" && session.access != nil)
    }

    @Test("the name of a stock: over two new keys in a row and back, in a run that ended before the key was held, from its second place, and apart from a service with a stock of its own")
    func theNameOfAStock() {
        let defaults = AppStorageKeys.store
        let kept = OSAllocatedUnfairLock(initialState: [String: String]())
        let shelf = IdentityShelf(read: { key in kept.withLock { $0[key].map { .value($0) } ?? .missing } },
                                  write: { value, key in kept.withLock { $0[key] = value }; return true })
        func name(_ service: String) -> String? { StockService.name(of: .init(service: service, owner: "anna"), in: defaults, shelf: shelf) }
        func accept(_ next: String, over held: String, standing: Set<String> = []) -> Bool {
            StockService.note(next, succeeds: held, owner: "anna", in: defaults, shelf: shelf, stands: { standing.contains($0) })
        }
        let first = MaerSyncIdentity(service: "one", owner: "anna").scope
        #expect(name("one") == first)
        #expect(accept("two", over: "one") && accept("three", over: "two"))
        #expect(name("one") == first, "a run that ended before the new key was held finds another name")
        #expect(name("two") == first && name("three") == first)
        #expect(accept("one", over: "three") && name("one") == first)
        defaults.removeObject(forKey: StockService.key)
        #expect(name("three") == first, "the second place does not bring it back")

        let own = MaerSyncIdentity(service: "other", owner: "anna").scope
        #expect(accept("other", over: "one", standing: [own]))
        #expect(name("other") == own, "two services with a stock each became one")

        // A damaged value here takes the copy of the second place, never the
        // other way round; two damaged ones name nobody.
        #expect(accept("two", over: "one"))
        let good = kept.withLock { $0 }
        defaults.set("{", forKey: StockService.key)
        #expect(name("three") == first && kept.withLock { $0 } == good, "a damaged value counts, or went over the good one")
        defaults.set("{", forKey: StockService.key)
        kept.withLock { $0 = $0.mapValues { _ in "{" } }
        #expect(name("three") == nil && !accept("five", over: "one"), "a name out of a damaged value")
        defaults.removeObject(forKey: StockService.key)
        kept.withLock { $0 = good }

        struct Unread: Error {}
        #expect(!StockService.note("four", succeeds: "one", owner: "anna", in: defaults, shelf: shelf, stands: { _ in throw Unread() }),
                "a key was let through over a shelf nobody could read")
        let locked = IdentityShelf(read: { _ in .unreadable }, write: { _, _ in false })
        defaults.removeObject(forKey: StockService.key)
        #expect(StockService.name(of: .init(service: "three", owner: "anna"), in: defaults, shelf: locked) == nil,
                "a name made while nothing reads is another account's")
    }

    // MARK: - A service set up again

    private final class Signed {
        var identity: MaerSyncIdentity?
        init(_ identity: MaerSyncIdentity) { self.identity = identity }
    }

    private static let service = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")

    private func session(_ signed: Signed, _ transport: MaerSyncCarrierTests.FakeTransport) -> MaerSyncSession {
        MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(), access: { Self.service },
                        identity: { signed.identity }, deviceId: { "dev-a" }, defaults: AppStorageKeys.store)
    }

    private func read(_ session: MaerSyncSession) async {
        await session.refresh(by: "witness")
        await eventually("the round ended") { session.refreshSettled }
    }

    /// The service with one stand, one list and one choice at version one,
    /// read by the session; then the person accepts its new key.
    private func readThenRenewed(_ transport: MaerSyncCarrierTests.FakeTransport, _ signed: Signed) async throws -> MaerSyncSession {
        _ = transport.foreignWrite(kind: MaerSyncSession.standsKind, scope: "", body: try MaerSyncStandsWire.encode(["rss:a:1": [10, 1_000]]))
        for kind in [MaerSyncSession.playlistsKind, MaerSyncSession.choicesKind] {
            _ = transport.foreignWrite(kind: kind, scope: "", body: MaerSyncCarrierTests.FakeTransport.document("mine"))
        }
        let session = session(signed, transport)
        await read(session)
        try #require(session.stands["rss:a:1"] == [10, 1_000], "the precondition: the service is read")
        try #require(StockService.note("new-key", succeeds: "old-key", owner: "anna", in: AppStorageKeys.store, shelf: .absent, stands: { _ in false }))
        return session
    }

    private func text(_ transport: MaerSyncCarrierTests.FakeTransport, _ kind: String) -> String {
        transport.documents[MaerSyncCarrierTests.FakeTransport.key(kind, "")].map { String(decoding: $0.body, as: UTF8.self) } ?? ""
    }

    @Test("a service set up again: an empty one takes nothing away and gets what this device holds; one another device began is joined, also at the version held before",
          arguments: [true, false])
    func aServiceSetUpAgainGetsTheStock(empty: Bool) async throws {
        let transport = MaerSyncCarrierTests.FakeTransport()
        let signed = Signed(.init(service: "old-key", owner: "anna"))
        let session = try await readThenRenewed(transport, signed)
        let carrier = MaerSyncStandCarrier(session: session)
        transport.documents = [:]
        if !empty {
            _ = transport.foreignWrite(kind: MaerSyncSession.standsKind, scope: "", body: try MaerSyncStandsWire.encode(["rss:b:1": [20, 2_000]]))
        }
        signed.identity = .init(service: "new-key", owner: "anna")
        session.reloadAccess()
        #expect(session.stands["rss:a:1"] == [10, 1_000], "the stands went with the old key")
        await read(session)
        #expect(session.stands["rss:a:1"] == [10, 1_000], "nothing there took a stand away")
        #expect(try transport.stands()["rss:a:1"] == [10, 1_000], "the stands did not go up")
        #expect(try transport.stands()["rss:b:1"] == (empty ? nil : [20, 2_000]), "another device's stand was written over")
        for kind in [MaerSyncSession.playlistsKind, MaerSyncSession.choicesKind] {
            #expect(text(transport, kind).contains("mine"), "\(kind) did not go up")
        }
        carrier.write(upserts: ["rss:a:2": [30, 3_000]], removing: [], by: "witness")
        await eventually("the carrier of before still writes") { (try? transport.stands()["rss:a:2"]) == [30, 3_000] }
    }

    @Test("a run that ended between holding the new key and the carry: the next start finds the state under the key before, and joins a document at the very version read before")
    func aStartFinishesTheCarry() async throws {
        let transport = MaerSyncCarrierTests.FakeTransport()
        let signed = Signed(.init(service: "old-key", owner: "anna"))
        _ = try await readThenRenewed(transport, signed)
        transport.documents = [:]
        _ = transport.foreignWrite(kind: MaerSyncSession.standsKind, scope: "", body: try MaerSyncStandsWire.encode(["rss:b:1": [20, 2_000]]))
        signed.identity = .init(service: "new-key", owner: "anna")
        let next = session(signed, transport)
        #expect(next.stands["rss:a:1"] == [10, 1_000], "what the run before held stayed under the old key")
        await read(next)
        #expect(next.stands["rss:b:1"] == [20, 2_000], "the new service's document counts as read")
        #expect(try transport.stands() == ["rss:a:1": [10, 1_000], "rss:b:1": [20, 2_000]], "the two are not joined at the service")
        signed.identity = .init(service: "new-key", owner: "bert")
        #expect(session(signed, transport).stands.isEmpty, "another account found it")
    }

    @Test("another account of the service signs in after its key changed: what it left under the key before is there at once, without a restart")
    func aSwitchFinishesTheCarry() async throws {
        let transport = MaerSyncCarrierTests.FakeTransport()
        let signed = Signed(.init(service: "old-key", owner: "bert"))
        let session = try await readThenRenewed(transport, signed)
        signed.identity = .init(service: "new-key", owner: "anna")
        session.reloadAccess()
        #expect(session.stands.isEmpty, "the precondition: anna has none")
        signed.identity = .init(service: "new-key", owner: "bert")
        session.reloadAccess()
        #expect(session.stands["rss:a:1"] == [10, 1_000], "bert's state waits for a restart")
        #expect(session.waitsForRead, "it is written before the new service is read")
    }

    @Test("Fence: no family names its account past the one place", .needsTheSources)
    func oneNameForEveryFamily() {
        let texts = ProjectFileIntegrityTests.sourceTexts(in: ["Sources"])
        let past = texts.filter { SyncContractFenceTests.stripped($0.text).contains("session.identity?.scope") }.map(\.name)
        #expect(past.isEmpty, "the account by the service's key, which changes: \(past)")
        for name in ["UserChoiceCloudSync.swift", "MaerPlaylistCloudSync.swift", "PodcastCloudSync.swift", "FeedAuthSync.swift",
                     "ListeningStats.swift", "PodcastListenLog.swift", "ListenHistory.swift", "PlaybackNotices.swift"] {
            let asks = texts.first { $0.name == name }.map { SyncContractFenceTests.stripped($0.text).contains("AccessFollowers.identity") }
            #expect(asks == true, "\(name) names its account otherwise")
        }
    }
}
#endif
