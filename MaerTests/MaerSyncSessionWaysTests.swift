// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The ways of the session of the service at their edges: a document in a
/// newer form, one that does not read, a token replaced while
/// a round ran, and what an open page hears of a stop.
@MainActor
@Suite(.ownStores)
struct MaerSyncSessionWaysTests {
    typealias FakeTransport = MaerSyncCarrierTests.FakeTransport
    typealias FakeAnnouncer = MaerSyncCarrierTests.FakeAnnouncer

    /// Answers with one failure, or only a request that carries the token in
    /// `refused`; the others find an empty service. A fetch lets `before` run
    /// first.
    @MainActor
    final class FailingTransport: MaerSyncTransport {
        let failure: MaerSyncFailure
        var refused: MaerSyncAccess?
        var before: (() async -> Void)?
        /// The access the failing requests carried.
        var asked: [MaerSyncAccess] = []

        init(_ failure: MaerSyncFailure) { self.failure = failure }

        func fetch(kind: String, scope: String, access: MaerSyncAccess) async throws -> MaerSyncDocument? {
            asked.append(access)
            if let run = before {
                before = nil
                await run()
            }
            try answer(access)
            return nil
        }
        private func answer(_ access: MaerSyncAccess) throws {
            guard let refused, refused != access else { throw failure }
        }
        func write(kind: String, scope: String, body: Data, format: Int, ifMatch: String?,
                   declaredShrink: Bool, access: MaerSyncAccess) async throws -> MaerSyncWriteOutcome {
            try answer(access)
            return .written(etag: "1")
        }
        func list(kind: String, access: MaerSyncAccess) async throws -> [MaerSyncListed] {
            try answer(access)
            return []
        }
        func token(owner: String, proof: Secret, device: String, at baseURL: URL) async throws -> Secret { throw failure }
        func salt(owner: String, at baseURL: URL) async throws -> MaerSyncSalt { throw failure }
        func changePassword(owner: String, device: String, current: MaerSyncCurrent,
                            new: MaerSyncNewPassword, at baseURL: URL) async throws -> Secret { throw failure }
        func health(at baseURL: URL) async throws -> Int? { throw failure }
        func serviceKey(at baseURL: URL) async throws -> MaerSyncServiceKey { throw failure }
    }

    final class Box {
        var access: MaerSyncAccess?
        var identity: MaerSyncIdentity?
        var unknown = false
        init(_ access: MaerSyncAccess? = nil) { self.access = access }
    }

    private static let service = URL(string: "https://sync.example.test")!
    private static let access = MaerSyncAccess(baseURL: service, token: "a-token")

    private func suite() -> (UserDefaults, String) {
        let name = "session-ways-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func session(_ transport: any MaerSyncTransport, _ box: Box? = nil, announcer: FakeAnnouncer = FakeAnnouncer(),
                         defaults: UserDefaults, ownFormats: [String: Int]? = nil) -> MaerSyncSession {
        let box = box ?? Box(Self.access)
        return MaerSyncSession(transport: transport, announcer: announcer, access: { box.access }, identity: { box.identity },
                               accessUnknown: { box.unknown }, deviceId: { "dev-a" }, defaults: defaults, ownFormats: ownFormats)
    }

    private let lists = MaerPlaylistMerge.Snapshot(lists: ["l": .init(name: "l", updatedAt: 1_000, itemIds: ["jam:1"], device: "other")])

    // MARK: - A document in a newer form

    @Test("a build that reads the newer form reads the stands of the other device before it writes", arguments: [true, false])
    func theNewerStandsAreReadAfterTheUpdate(rested: Bool) async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let form = MaerSyncStandsWire.format + 1
        let key = FakeTransport.key(MaerSyncSession.standsKind, "")
        transport.documents[key] = .init(body: try MaerSyncStandsWire.encode(["rss:x:1": [5, 500]]), format: form, version: 1)
        let older = session(transport, defaults: defaults)
        if rested {
            transport.refuseEveryWrite = "written at a newer format"
            older.enqueue(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        }
        await older.refresh(by: "witness")
        await older.settleStands()
        try #require(older.stands["rss:x:1"] == nil, "the precondition: the older build does not read the form")
        try #require((older.formatHolds[MaerSyncSession.standsKind] != nil) == rested)
        transport.refuseEveryWrite = nil

        let newer = session(transport, defaults: defaults, ownFormats: [MaerSyncSession.standsKind: form])
        await newer.refresh(by: "witness")
        #expect(newer.stands["rss:x:1"] == [5, 500], "the stands of the other device were never read")
        let stored = try MaerSyncStandsWire.decode(try #require(transport.documents[key]).body)
        #expect(stored["rss:x:1"] == [5, 500], "the write went over stands this device never read")
        #expect((stored["rss:a:1"] != nil) == rested, "what waited did not go out")
    }

    @Test("a build that reads the newer form reads the playlists of the account, and the body that waited does not go over them")
    func theNewerPlaylistsAreReadAfterTheUpdate() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let form = MaerSyncPlaylistWire.format + 1
        let key = FakeTransport.key(MaerSyncSession.playlistsKind, "")
        let theirs = try MaerSyncPlaylistWire.encode(lists)
        transport.documents[key] = .init(body: theirs, format: form, version: 1)
        transport.refuseEveryWrite = "written at a newer format"
        let older = session(transport, defaults: defaults)
        await older.refresh(by: "witness")
        older.writePlaylists(try MaerSyncPlaylistWire.encode(.init()), by: "witness")
        await older.refresh(by: "witness")
        try #require(older.formatHolds[MaerSyncSession.playlistsKind] != nil, "the precondition: the playlists rest")
        transport.refuseEveryWrite = nil

        let newer = session(transport, defaults: defaults, ownFormats: [MaerSyncSession.playlistsKind: form])
        var asked = 0
        newer.onPlaylistsChange = { asked += 1 }
        await newer.refresh(by: "witness")
        #expect(newer.playlistsBody == theirs, "the playlists of the account were never read")
        #expect(transport.documents[key]?.body == theirs, "the body that waited went over playlists this device never read")
        #expect(asked > 0, "the runner was not told")
    }

    // MARK: - A whole document that does not read

    @Test("a whole document that does not read is said in the log", arguments: [MaerSyncSession.playlistsKind, MaerSyncSession.choicesKind])
    func anUnreadableDocumentIsSaid(kind: String) async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let start = Date()
        transport.documents[FakeTransport.key(kind, "")] = .init(body: Data("{\"lists\": {".utf8), format: 1, version: 81_723)
        await session(transport, defaults: defaults).refresh(by: "witness")
        let lines = try AppLogLines.library(since: start, prefix: "MAERSYNC \(kind) unreadable version=81723")
        #expect(lines.count == 1, "\(lines)")
    }

    // MARK: - The access

    @Test("a token refused after a new one took its place does not sign the new one out")
    func aLateRefusalOfTheOldTokenIsNoSignOut() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let box = Box(Self.access)
        let transport = FailingTransport(.passwordChanged)
        transport.refused = Self.access
        let session = session(transport, box, defaults: defaults)
        let renewed = MaerSyncAccess(baseURL: Self.service, token: "b-token")
        // The change of the password ends while the first request is out.
        transport.before = { [unowned session] in
            box.access = renewed
            session.reloadAccess()
        }
        await session.refresh(by: "witness")
        #expect(transport.asked.first == Self.access, "the precondition: the first request carried the old token")
        #expect(!session.unauthorized && !session.passwordWithdrawn, "the refusal of the old token signed the new one out")
        let before = transport.asked.count
        await session.refresh(by: "witness")
        #expect(transport.asked.dropFirst(before).allSatisfy { $0 == renewed } && transport.asked.count > before,
                "no round ran under the new token")
        // A refusal of the token in force still stops the rounds.
        transport.refused = renewed
        await session.refresh(by: "witness")
        #expect(session.unauthorized && session.passwordWithdrawn)
    }

    @Test("a sign-in over an access that did not read lets the state be kept again")
    func aSignInEndsTheUnknownAccess() throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let box = Box()
        box.unknown = true
        let transport = FakeTransport()
        transport.offline = true
        let session = session(transport, box, defaults: defaults)
        try #require(session.accessUnknown)
        session.enqueue(upserts: ["rss:u:1": [5, 5_000]], removing: [], by: "witness")

        box.access = MaerSyncIdentityTests.accessA
        box.identity = MaerSyncIdentityTests.identityA
        box.unknown = false
        session.reloadAccess()
        #expect(!session.accessUnknown)
        session.enqueue(upserts: ["rss:a:1": [1, 1_000]], removing: [], by: "witness")
        let queued = CarrierStandRows.matching(defaults).rows(MaerSyncIdentityTests.identityA.keyed(MaerSyncSession.queueKey))
        #expect(queued["rss:a:1"] == [1, 1_000], "nothing is kept after the sign-in")
        #expect(queued["rss:u:1"] == nil, "a write of the unknown window landed under the account")
    }

    @Test("an access that cannot be read is said by the page and the card, not shown as syncing or as signed out", arguments: [true, false])
    func anUnreadAccessIsSaid(signedIn: Bool) {
        #expect(MaerSyncStanding.standing(syncAcrossDevices: true, signedIn: signedIn, accessUnread: true) == .accessUnread)
        #expect(MaerSyncStanding.standing(syncAcrossDevices: false, signedIn: signedIn, accessUnread: true) == .switchedOff)
        #expect(MaerSyncStanding.footer(standing: .accessUnread, signedIn: true) == .serviceStands)
        #expect(!SourceMapSyncLine.of(.accessUnread, host: nil).connected)
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let box = Box()
        box.unknown = true
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        let session = session(FakeTransport(), box, defaults: defaults)
        #expect(MaerSyncStandingReader.current(session: session).standing == .accessUnread)
    }

    // MARK: - What an open page hears

    @Test("a round that stops for good rings with the stop already set", arguments: [
        MaerSyncFailure.unauthorized, .passwordChanged, .serviceIsOlder, .serviceKeyChanged(held: "AAAA", offered: "BBBB"),
    ])
    func everyStopRings(failure: MaerSyncFailure) async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let session = session(FailingTransport(failure), defaults: defaults)
        var heard: [Bool] = []
        var withdrawn = false
        session.onRefusalChange = { [unowned session] in
            heard.append(session.halted)
            withdrawn = session.passwordWithdrawn
        }
        await session.refresh(by: "witness")
        #expect(session.halted, "the precondition: the round stopped")
        #expect(heard.last == true, "an open page never hears the stop: \(heard)")
        #expect(withdrawn == (failure == .passwordChanged), "the ring came before its reason")
    }

    // MARK: - An occasion that joins a waiting pull

    @Test("an occasion that joins a waiting pull has every kind read, also those the socket announces")
    func aJoinedPullReadsAll() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport(), announcer = FakeAnnouncer()
        let session = session(transport, announcer: announcer, defaults: defaults)
        await session.refresh(by: "start")
        #expect(announcer.isOpen, "the precondition: the socket carries")
        let key = FakeTransport.key(MaerSyncSession.standsKind, "")
        func reads() -> Int { transport.fetches.filter { $0 == key }.count }
        let before = reads()
        var waiting: [Task<Void, Never>] = []
        transport.answerHeld = (MaerSyncSession.standsKind, {
            // The first round stands in its fetch: the pull waits behind it,
            // then the scene joins the pull.
            waiting.append(Task { await session.refresh(by: MaerSyncSession.pullCaller) })
            while session.peakRounds < 2 { await Task.yield() }
            waiting.append(Task { await session.refresh(by: "scene active") })
            for _ in 0..<20 { await Task.yield() }
        })
        await session.refresh(by: "path change")
        for task in waiting { await task.value }
        #expect(session.peakRounds == 2, "the precondition: the scene joined, it made no third round")
        #expect(reads() == before + 2, "the scene joined a pull that left the stands out")
    }

    // MARK: - The page's answer to a changed key

    @Test("accepting a key goes without a sign-in only at the service this device is signed in to, over a token that counts")
    func aKeyAloneIsEnoughOnlyThere() {
        typealias KeyChange = MaerSyncSettingsView.KeyChange
        let stored = "https://sync.example.test"
        let here = KeyChange(held: "AAAA", offered: "BBBB", address: "https://Sync.example.test/")
        let elsewhere = KeyChange(held: "AAAA", offered: "BBBB", address: "https://other.example.test")
        #expect(!here.needsSignIn(signedIn: true, tokenRefused: false, stored: stored))
        #expect(here.needsSignIn(signedIn: true, tokenRefused: true, stored: stored), "a refused token carries nothing under any key")
        #expect(elsewhere.needsSignIn(signedIn: true, tokenRefused: false, stored: stored), "the typed password was never used")
        #expect(here.needsSignIn(signedIn: false, tokenRefused: false, stored: stored))
        let met = MaerSyncKeyChange(held: "AAAA", offered: "BBBB")
        #expect(KeyChange.event(ofRound: met, stored: stored, typed: stored) == KeyChange(held: "AAAA", offered: "BBBB", address: stored))
        #expect(KeyChange.event(ofRound: met, stored: stored, typed: "https://other.example.test") == nil)
    }

    // MARK: - The numbers and the names of a service

    @Test("a wait of any length is said in minutes, the largest number included")
    func theLongestWaitIsSaid() {
        #expect(MaerSyncWait.minutes(Int.max) == Int.max / 60 + 1)
        #expect([-5, 0, 1, 60, 61, 120].map(MaerSyncWait.minutes) == [1, 1, 1, 1, 2, 2])
    }

    @Test("an address with the port of its scheme spelled out is the same service, and a pin held under the spelled one still counts")
    func theDefaultPortIsNoOtherService() throws {
        let host = "\(UUID().uuidString.lowercased()).test"
        let plain = try #require(URL(string: "https://\(host)")), spelled = try #require(URL(string: "https://\(host):443"))
        #expect(ServiceKeyPin.account(for: plain) == ServiceKeyPin.account(for: spelled))
        let open = try #require(URL(string: "http://\(host):80")), other = try #require(URL(string: "https://\(host):8443"))
        #expect(ServiceKeyPin.account(for: open) == ServiceKeyPin.account(for: plain))
        #expect(ServiceKeyPin.account(for: other) != ServiceKeyPin.account(for: plain))
        try #require(KeychainStore.save("AAAA-BBBB", forKey: "serviceKeyPin:\(host):443"))
        #expect(ServiceKeyPin.read(for: spelled) == .held("AAAA-BBBB"), "the pin held before was forgotten: the next key counts as a first one")
        #expect(ServiceKeyPin.read(for: plain) == .held("AAAA-BBBB"))
        try #require(ServiceKeyPin.hold("CCCC-DDDD", for: spelled))
        #expect(ServiceKeyPin.read(for: spelled) == .held("CCCC-DDDD"), "the accepted key stands behind the old one")
    }
}
#endif
