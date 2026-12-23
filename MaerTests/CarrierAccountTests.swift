// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A carrier of the service writes and reads only for the account it was
/// made under: after a sign-out or a switch, what a carrier of A still
/// writes is dropped, and it reads nothing of the next account.
@MainActor
struct CarrierAccountTests {
    typealias FakeTransport = MaerSyncCarrierTests.FakeTransport
    typealias Box = MaerSyncIdentityTests.Box
    typealias Pots = [String: [String: FakeTransport.Stored]]

    private struct Rig {
        let session: MaerSyncSession
        let transport: FakeTransport
        let box: Box
        let suite: String
    }

    private func rig(identity: MaerSyncIdentity = MaerSyncIdentityTests.identityA) -> Rig {
        let suite = "maer-carrier-account-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let transport = FakeTransport()
        let box = Box()
        box.access = MaerSyncIdentityTests.accessA
        box.identity = identity
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { box.access }, identity: { box.identity },
                                      deviceId: { "dev-a" }, defaults: defaults)
        return Rig(session: session, transport: transport, box: box, suite: suite)
    }

    private func settle(_ condition: () -> Bool = { false }) async {
        for _ in 0..<400 where !condition() { await Task.yield() }
    }

    private func read(_ rig: Rig) async {
        await rig.session.refresh(by: "witness")
        await settle { rig.session.refreshSettled }
    }

    /// Signs out: no access, no account; the fake keeps the account's pot.
    private func signOut(_ rig: Rig, pots: inout Pots) {
        if let current = rig.box.identity { pots[current.scope] = rig.transport.documents }
        rig.transport.documents = [:]
        rig.box.identity = nil
        rig.box.access = nil
        rig.session.reloadAccess()
    }

    /// Signs in (after a sign-out, or straight from another account).
    private func signIn(_ rig: Rig, as identity: MaerSyncIdentity, pots: inout Pots) {
        if let current = rig.box.identity { pots[current.scope] = rig.transport.documents }
        rig.transport.documents = pots[identity.scope] ?? [:]
        rig.box.identity = identity
        rig.box.access = identity == MaerSyncIdentityTests.identityB ? MaerSyncIdentityTests.accessB : MaerSyncIdentityTests.accessA
        rig.session.reloadAccess()
    }

    private func writes(_ rig: Rig, _ kind: String, after count: Int) -> Int {
        rig.transport.writes.dropFirst(count).filter { $0.kind == kind }.count
    }

    private let claim = PlaybackClaim(deviceId: "dev-a", itemId: "rss:a:1", t: 1_700_000_000_000, position: 10, deviceName: "A")
    private let pot = ListeningStatsData(secondsPerDay: ["2026-12-13": 60], secondsPerItem: ["rss:a:1": 60])
    private let lists: MaerPlaylistMerge.Snapshot = {
        var snapshot = MaerPlaylistMerge.Snapshot()
        snapshot.lists["l1"] = MaerPlaylistMerge.Entry(name: "Abends", updatedAt: 1_700_000_010, itemIds: ["rss:a:1"])
        return snapshot
    }()

    // MARK: Dropped after a sign-out or a switch

    @Test("case 1: a stand a carrier of A writes after the sign-out reaches neither B's mirror nor B's pot")
    func aStandAfterTheSignOutStaysOut() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        var pots: Pots = [:]
        await read(rig)
        let carrier = MaerSyncStandCarrier(session: rig.session)
        signOut(rig, pots: &pots)
        carrier.write(upserts: ["rss:a:2": [50, 2_000]], removing: [], by: "witness")
        signIn(rig, as: MaerSyncIdentityTests.identityB, pots: &pots)
        await read(rig)
        await settle()
        #expect(rig.session.stands["rss:a:2"] == nil, "a write of A's carrier after the sign-out stands in B's mirror")
        #expect(try rig.transport.stands()["rss:a:2"] == nil, "a write of A's carrier after the sign-out reached B's pot")
    }

    @Test("case 2: a carrier of A reads nothing of B after the switch")
    func aCarrierOfAReadsNothingOfB() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        var pots: Pots = [:]
        await read(rig)
        let carrier = MaerSyncStandCarrier(session: rig.session)
        signIn(rig, as: MaerSyncIdentityTests.identityB, pots: &pots)
        _ = rig.transport.foreignWrite(kind: MaerSyncSession.standsKind, scope: "",
                                   body: try MaerSyncStandsWire.encode(["rss:b:1": [5, 9_000]]))
        await read(rig)
        #expect(rig.session.stands["rss:b:1"] != nil, "the precondition: B's stand is read")
        #expect(carrier.stands().isEmpty, "A's carrier reads B's stands")
    }

    @Test("case 3: a claim a carrier of A writes after the switch is dropped")
    func aClaimAfterTheSwitchIsDropped() async {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        var pots: Pots = [:]
        await read(rig)
        let carrier = MaerSyncClaimCarrier(session: rig.session)
        signIn(rig, as: MaerSyncIdentityTests.identityB, pots: &pots)
        await read(rig)
        let before = rig.transport.writes.count
        carrier.write(claim)
        await read(rig)
        await settle()
        #expect(writes(rig, MaerSyncSession.claimKind, after: before) == 0, "A's carrier wrote a claim into B's account")
    }

    @Test("case 4: a pot a carrier of A publishes after the switch is dropped")
    func aPotAfterTheSwitchIsDropped() async {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        var pots: Pots = [:]
        await read(rig)
        let carrier = MaerSyncStatsCarrier(session: rig.session)
        signIn(rig, as: MaerSyncIdentityTests.identityB, pots: &pots)
        await read(rig)
        let before = rig.transport.writes.count
        carrier.publish(pot, deviceId: "dev-a", by: "witness")
        await read(rig)
        await settle()
        #expect(writes(rig, MaerSyncSession.statsKind, after: before) == 0, "A's carrier published into B's account")
    }

    @Test("case 5: choices a carrier of A stores after the switch are dropped")
    func choicesAfterTheSwitchAreDropped() async {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        var pots: Pots = [:]
        await read(rig)
        let carrier = MaerSyncChoiceCarrier(session: rig.session)
        signIn(rig, as: MaerSyncIdentityTests.identityB, pots: &pots)
        await read(rig)
        let before = rig.transport.writes.count
        carrier.storeBlob(["radio.favorites": ["a"]])
        await read(rig)
        await settle()
        #expect(writes(rig, MaerSyncSession.choicesKind, after: before) == 0, "A's carrier stored choices into B's account")
    }

    @Test("case 6: playlists a carrier of A stores after the switch are dropped, and it holds nothing of B")
    func playlistsAfterTheSwitchAreDropped() async {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        var pots: Pots = [:]
        await read(rig)
        let carrier = MaerSyncPlaylistCarrier(session: rig.session)
        signIn(rig, as: MaerSyncIdentityTests.identityB, pots: &pots)
        await read(rig)
        // B's own carrier stores B's lists.
        let bCarrier = MaerSyncPlaylistCarrier(session: rig.session)
        bCarrier.store(lists)
        await read(rig)
        #expect(bCarrier.held().lists["l1"] != nil, "the precondition: B holds its lists")
        #expect(carrier.held().lists.isEmpty, "A's carrier holds B's lists")
        let before = rig.transport.writes.count
        carrier.store(MaerPlaylistMerge.Snapshot())
        await read(rig)
        await settle()
        #expect(writes(rig, MaerSyncSession.playlistsKind, after: before) == 0, "A's carrier stored playlists into B's account")
    }

    @Test("case 8: the same carrier writes before the sign-out, and what it writes after it stays out")
    func beforeAndAfterTheSignOut() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        var pots: Pots = [:]
        await read(rig)
        let carrier = MaerSyncStandCarrier(session: rig.session)
        carrier.write(upserts: ["rss:a:1": [10, 1_000]], removing: [], by: "witness")
        await settle { (try? rig.transport.stands()["rss:a:1"]) != nil }
        #expect(try rig.transport.stands()["rss:a:1"] != nil, "the precondition: the write before the sign-out arrived at A")
        signOut(rig, pots: &pots)
        carrier.write(upserts: ["rss:a:3": [30, 3_000]], removing: [], by: "witness")
        #expect(rig.session.stands["rss:a:3"] == nil, "the write after the sign-out stands under the keys without an account")
    }

    // MARK: Stays as it is

    @Test("case 10: a carrier of A writes and reads while A is signed in")
    func aCarrierOfAWorksForA() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        await read(rig)
        let carrier = MaerSyncStandCarrier(session: rig.session)
        carrier.write(upserts: ["rss:a:1": [10, 1_000]], removing: [], by: "witness")
        await settle { (try? rig.transport.stands()["rss:a:1"]) != nil }
        #expect(try rig.transport.stands()["rss:a:1"] == [10, 1_000])
        #expect(carrier.stands()["rss:a:1"] == [10, 1_000])
    }

    @Test("case 11: signed out and in again as A, the same carrier writes again")
    func theSameAccountAgainIsNoSwitch() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        var pots: Pots = [:]
        await read(rig)
        let carrier = MaerSyncStandCarrier(session: rig.session)
        signOut(rig, pots: &pots)
        signIn(rig, as: MaerSyncIdentityTests.identityA, pots: &pots)
        await read(rig)
        carrier.write(upserts: ["rss:a:4": [40, 4_000]], removing: [], by: "witness")
        await settle { (try? rig.transport.stands()["rss:a:4"]) != nil }
        #expect(try rig.transport.stands()["rss:a:4"] == [40, 4_000], "the same account after a sign-in counted as another")
    }

    @Test("the same account known by its pin instead of its address keeps its carrier")
    func aCarryKeepsTheCarrier() async throws {
        let byAddress = MaerSyncIdentity(service: "address:\(MaerSyncIdentityTests.accessA.baseURL.absoluteString)",
                                         owner: MaerSyncIdentityTests.identityA.owner)
        let rig = rig(identity: byAddress)
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        await read(rig)
        let carrier = MaerSyncStandCarrier(session: rig.session)
        rig.box.identity = MaerSyncIdentityTests.identityA
        rig.session.reloadAccess()
        #expect(rig.session.identity == MaerSyncIdentityTests.identityA, "the precondition: the identity was carried to the pin")
        await read(rig)
        carrier.write(upserts: ["rss:a:5": [50, 5_000]], removing: [], by: "witness")
        await settle { (try? rig.transport.stands()["rss:a:5"]) != nil }
        #expect(try rig.transport.stands()["rss:a:5"] == [50, 5_000], "a carried account dropped the carrier's write")
    }

    // MARK: Every way of the five carriers

    private struct Five {
        let stands: MaerSyncStandCarrier
        let claims: MaerSyncClaimCarrier
        let stats: MaerSyncStatsCarrier
        let playlists: MaerSyncPlaylistCarrier
        let choices: MaerSyncChoiceCarrier

        init(_ session: MaerSyncSession) {
            stands = MaerSyncStandCarrier(session: session)
            claims = MaerSyncClaimCarrier(session: session)
            stats = MaerSyncStatsCarrier(session: session)
            playlists = MaerSyncPlaylistCarrier(session: session)
            choices = MaerSyncChoiceCarrier(session: session)
        }
    }

    /// B signed in and read, with a document of another device of B in
    /// every family; the carriers were made while A was signed in.
    private func fiveOfAUnderB(_ rig: Rig) async throws -> Five {
        var pots: Pots = [:]
        await read(rig)
        let five = Five(rig.session)
        signIn(rig, as: MaerSyncIdentityTests.identityB, pots: &pots)
        let foreign = PlaybackClaim(deviceId: "dev-b", itemId: "rss:b:1", t: 1_700_000_000_000, position: 5, deviceName: "B")
        let documents: [(kind: String, scope: String, body: Data)] = [
            (MaerSyncSession.standsKind, "", try MaerSyncStandsWire.encode(["rss:b:1": [5, 9_000]])),
            (MaerSyncSession.claimKind, "dev-b", try MaerSyncClaimWire.encode(foreign)),
            (MaerSyncSession.statsKind, "dev-b", try MaerSyncStatsWire.encode(pot)),
            (MaerSyncSession.playlistsKind, "", try MaerSyncPlaylistWire.encode(lists)),
            (MaerSyncSession.choicesKind, "", try MaerSyncChoiceWire.encode(["sort.b": UserChoiceEntry(value: .string("b"), t: 1).plist])),
        ]
        for document in documents { rig.transport.foreignWrite(kind: document.kind, scope: document.scope, body: document.body) }
        await read(rig)
        return five
    }

    /// The eleven ways a carrier can touch the session, all once.
    private func goEveryWay(_ five: Five) {
        _ = five.stands.stands()
        five.stands.write(upserts: ["rss:a:9": [9, 9_000]], removing: ["rss:b:1"], by: "witness")
        _ = five.claims.claims()
        five.claims.write(claim)
        five.claims.remove(deviceId: "dev-b")
        _ = five.stats.pots()
        five.stats.publish(pot, deviceId: "dev-a", by: "witness")
        _ = five.playlists.held()
        five.playlists.store(MaerPlaylistMerge.Snapshot())
        _ = five.choices.loadBlob()
        five.choices.storeBlob(["sort.a": UserChoiceEntry(value: .string("a"), t: 2).plist])
    }

    @Test("case 7: every dropped read or write says its family and other account")
    func droppedSaysOtherAccount() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        let five = try await fiveOfAUnderB(rig)
        let since = Date()
        goEveryWay(five)
        let lines = Set(try AppLogLines.library(since: since, prefix: "MAERSYNC "))
        for family in ["stands", "claim", "stats", "playlists", "choices"] {
            for way in ["read", "write"] {
                #expect(lines.contains("MAERSYNC \(family) \(way) dropped: other account"), "no line for \(family) \(way)")
            }
        }
    }

    @Test("case 9: no read and no write of the five carriers of A touches what B holds, and B's own five read it")
    func noWayOfTheFiveCarriersCrosses() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        let five = try await fiveOfAUnderB(rig)
        let ofB = Five(rig.session)
        #expect(ofB.stands.stands()["rss:b:1"] == [5, 9_000] && ofB.claims.claims().map(\.deviceId) == ["dev-b"]
                && ofB.stats.pots()["dev-b"] == pot && ofB.playlists.held().lists["l1"] != nil
                && ofB.choices.loadBlob()["sort.b"] != nil, "the precondition: B's carriers read all five families")
        #expect(five.stands.stands().isEmpty, "stands read")
        #expect(five.claims.claims().isEmpty, "claim read")
        #expect(five.stats.pots().isEmpty, "stats read")
        #expect(five.playlists.held().lists.isEmpty, "playlists read")
        #expect(five.choices.loadBlob().isEmpty, "choices read")

        // The session takes a write into its state at once, before it sends.
        let session = rig.session
        let playlists = session.playlistsBody, choices = session.choicesBody
        goEveryWay(five)
        #expect(session.stands == ["rss:b:1": [5, 9_000]], "stands write")
        #expect(Array(session.claims.keys) == ["dev-b"], "claim write or removal")
        #expect(Array(session.statsBodies.keys) == ["dev-b"], "stats write")
        #expect(session.playlistsBody == playlists, "playlists write")
        #expect(session.choicesBody == choices, "choices write")
    }
}
#endif
