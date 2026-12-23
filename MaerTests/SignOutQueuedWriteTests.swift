// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A write of account A whose answer comes back after a sign-out never
/// reaches the next account: the plain keys a signed out device keeps are
/// taken over at the next sign-in, so nothing of A may land there.
@MainActor
struct SignOutQueuedWriteTests {
    typealias FakeTransport = MaerSyncCarrierTests.FakeTransport
    typealias Box = MaerSyncIdentityTests.Box

    private struct Rig {
        let session: MaerSyncSession
        let transport: FakeTransport
        let box: Box
        let suite: String
    }

    private func rig() -> Rig {
        let suite = "maer-signout-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let transport = FakeTransport()
        let box = Box()
        box.access = MaerSyncIdentityTests.accessA
        box.identity = MaerSyncIdentityTests.identityA
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { box.access }, identity: { box.identity },
                                      deviceId: { "dev-a" }, defaults: defaults)
        return Rig(session: session, transport: transport, box: box, suite: suite)
    }

    /// Gives what is under way its turns, where nothing shows its end: what
    /// must not happen has had the room to. No clock.
    private func turns() async {
        for _ in 0..<400 { await Task.yield() }
    }

    /// Signs out: no access, no account; the fake keeps the account's pot.
    private func signOut(_ rig: Rig, pots: inout [String: [String: FakeTransport.Stored]]) {
        if let current = rig.box.identity { pots[current.scope] = rig.transport.documents }
        rig.transport.documents = [:]
        rig.box.identity = nil
        rig.box.access = nil
        rig.session.reloadAccess()
    }

    private func signIn(_ rig: Rig, identity: MaerSyncIdentity, access: MaerSyncAccess,
                        pots: inout [String: [String: FakeTransport.Stored]]) {
        rig.transport.documents = pots[identity.scope] ?? [:]
        rig.box.identity = identity
        rig.box.access = access
        rig.session.reloadAccess()
    }

    @Test("a stands write of A whose answer comes after a sign-out and a sign-in of B leaves B without A's stand")
    func aStandOfANeverReachesB() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        var pots: [String: [String: FakeTransport.Stored]] = [:]
        var held = false
        var writesBeforeB = 0
        rig.transport.writeAnswerHeld = (MaerSyncSession.standsKind, { [self] in
            held = true
            signOut(rig, pots: &pots)
            signIn(rig, identity: MaerSyncIdentityTests.identityB, access: MaerSyncIdentityTests.accessB, pots: &pots)
            writesBeforeB = rig.transport.writes.count
        })
        rig.session.enqueue(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await eventually("the answer of the write is held") { held }
        #expect(held, "the precondition: the answer of A's write came after the sign-out")
        #expect(try MaerSyncStandsWire.decode(try #require(pots[MaerSyncIdentityTests.identityA.scope]?[
            FakeTransport.key(MaerSyncSession.standsKind, "")]).body)["rss:a:1"] != nil,
                "the precondition: the write landed in A's pot")

        // B listens before anything of B was read: the write waits for that.
        await turns()
        rig.session.enqueue(upserts: ["rss:b:1": [5, 9_000]], removing: [], by: "witness")
        await rig.session.settleStands()
        #expect(rig.transport.writes.count == writesBeforeB, "B wrote before its state was read")
        await rig.session.refresh(by: "witness")
        await eventually("the refresh settles") { rig.session.refreshSettled }
        // bearable, because a pot without a readable document holds no stand of B yet
        await eventually("B's write lands") { (try? rig.transport.stands()["rss:b:1"]) != nil }
        #expect(rig.session.stands["rss:a:1"] == nil, "A's stand stands in B's mirror")
        #expect(try rig.transport.stands()["rss:a:1"] == nil, "A's stand reached B's pot")
        #expect(try rig.transport.stands()["rss:b:1"] != nil, "the precondition: B writes")
        // B's pot was empty: B's first write asks for no version, never for A's.
        let bWrites = rig.transport.writes.dropFirst(writesBeforeB).filter { $0.kind == MaerSyncSession.standsKind }
        #expect(bWrites.first.map { $0.ifMatch == nil } == true, "B wrote with a version of A: \(bWrites.map(\.ifMatch))")
    }

    @Test("a choices write of A whose answer comes after a sign-out leaves no A body in the signed out session, and B's pot holds none")
    func aChoicesBodyOfANeverReachesB() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        var pots: [String: [String: FakeTransport.Stored]] = [:]
        await rig.session.refresh(by: "witness")
        await eventually("the refresh settles") { rig.session.refreshSettled }
        var held = false
        var bodyWhileOut: Data?
        rig.transport.writeAnswerHeld = (MaerSyncSession.choicesKind, { [self] in
            held = true
            signOut(rig, pots: &pots)
            await turns()
            bodyWhileOut = rig.session.choicesBody
            signIn(rig, identity: MaerSyncIdentityTests.identityB, access: MaerSyncIdentityTests.accessB, pots: &pots)
        })
        rig.session.writeChoices(try MaerSyncChoiceWire.encode(["annasChoice": ["t": 1_000.0, "v": "a"]]), by: "witness")
        await eventually("the answer of the write is held") { held }
        #expect(held, "the precondition: the answer of A's write came after the sign-out")
        #expect(pots[MaerSyncIdentityTests.identityA.scope]?[FakeTransport.key(MaerSyncSession.choicesKind, "")]
            .map { String(decoding: $0.body, as: UTF8.self).contains("annasChoice") } == true,
                "the precondition: the write landed in A's pot")
        // What the signed out session holds is what the plain keys hold; the
        // next sign-in takes it over.
        #expect(bodyWhileOut.map { String(decoding: $0, as: UTF8.self).contains("annasChoice") } != true,
                "A's body stands in the signed out session")

        await rig.session.refresh(by: "witness")
        await eventually("the refresh settles") { rig.session.refreshSettled }
        let bChoices = rig.transport.documents[FakeTransport.key(MaerSyncSession.choicesKind, "")]
        #expect(bChoices.map { String(decoding: $0.body, as: UTF8.self).contains("annasChoice") } != true,
                "A's choices reached B's pot")
        #expect(rig.session.choicesBody.map { String(decoding: $0, as: UTF8.self).contains("annasChoice") } != true,
                "A's choices stand in B's mirror")
    }

    @Test("same account: a write whose answer comes after a sign-out arrives at A, and A is as before")
    func sameAccountTheWriteArrives() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        var pots: [String: [String: FakeTransport.Stored]] = [:]
        var held = false
        rig.transport.writeAnswerHeld = (MaerSyncSession.standsKind, { [self] in
            held = true
            signOut(rig, pots: &pots)
            signIn(rig, identity: MaerSyncIdentityTests.identityA, access: MaerSyncIdentityTests.accessA, pots: &pots)
        })
        rig.session.enqueue(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await eventually("the answer of the write is held") { held }
        #expect(held, "the precondition: the answer came after the sign-out")
        await rig.session.refresh(by: "witness")
        await eventually("the refresh settles") { rig.session.refreshSettled }
        #expect(try rig.transport.stands()["rss:a:1"] == [100, 1_000], "A's write did not arrive at A")
        #expect(rig.session.stands["rss:a:1"] == [100, 1_000], "A's mirror lost its own stand")
    }

    @Test("a stand of its own while signed out goes with the next account, as before")
    func ownStandWhileSignedOutGoesAlong() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        var pots: [String: [String: FakeTransport.Stored]] = [:]
        signOut(rig, pots: &pots)
        rig.session.enqueue(upserts: ["rss:o:1": [7, 5_000]], removing: [], by: "witness")
        signIn(rig, identity: MaerSyncIdentityTests.identityB, access: MaerSyncIdentityTests.accessB, pots: &pots)
        await rig.session.refresh(by: "witness")
        await eventually("the refresh settles") { rig.session.refreshSettled }
        #expect(try rig.transport.stands()["rss:o:1"] == [7, 5_000], "the own stand of the signed out device did not go along")
    }
}
#endif
