// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The pull while playing, against a socket that carries: the socket
/// announces every kind it knows, so the pull reads none of them; it stays
/// the occasion that finds a silent socket and opens a dead one, and a
/// round after a drop reads everything again.
@MainActor
struct MaerSyncPullTests {
    typealias FakeTransport = MaerSyncCarrierTests.FakeTransport
    typealias FakeAnnouncer = MaerSyncCarrierTests.FakeAnnouncer

    final class Clock {
        var now: Double = 1_000_000
    }

    /// The occasion of the pull while playing (`PodcastCloudSync.pullIfDue`).
    static let pull = "tick"

    private let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")

    private func rig(announcedKinds: Set<String>? = nil)
        -> (session: MaerSyncSession, transport: FakeTransport, announcer: FakeAnnouncer, clock: Clock, suite: String) {
        let suite = "maer-pull-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let transport = FakeTransport()
        let announcer = FakeAnnouncer()
        let clock = Clock()
        let access = self.access
        let session = MaerSyncSession(transport: transport, announcer: announcer, access: { access },
                                      deviceId: { "dev-a" }, defaults: defaults,
                                      announcedKinds: announcedKinds, clock: { clock.now })
        return (session, transport, announcer, clock, suite)
    }

    private func foreignStand(_ transport: FakeTransport) throws {
        transport.foreignWrite(kind: MaerSyncSession.standsKind, scope: "",
                               body: try MaerSyncStandsWire.encode(["rss:b:2": [300, 7_000]]))
    }

    /// What a round asked of the service: fetched documents and listings.
    private func asked(_ transport: FakeTransport, during round: () async -> Void) async -> (fetches: Int, listings: Int) {
        let fetches = transport.fetches.count, listings = transport.listings
        await round()
        return (transport.fetches.count - fetches, transport.listings - listings)
    }

    @Test("the rule: only the pull against a carrying socket leaves out a kind the socket announces")
    func theRuleOverItsFourInputs() {
        let announced: Set<String> = [MaerSyncSession.standsKind]
        for isPull in [false, true] {
            for carries in [false, true] {
                for kind in [MaerSyncSession.standsKind, "not-announced"] {
                    let leftOut = isPull && carries && kind == MaerSyncSession.standsKind
                    #expect(MaerSyncLiveness.reads(kind: kind, isPull: isPull, socketCarries: carries, announcedKinds: announced)
                            == !leftOut, "pull \(isPull) carries \(carries) kind \(kind)")
                }
            }
        }
        #expect(MaerSyncSession.pullCaller == PodcastCloudSync.pullCaller, "the session knows the pull by another name")
    }

    @Test("a pull while the socket carries reads nothing")
    func aCarryingPullReadsNothing() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        await rig.session.refresh(by: "start")
        await eventually("the rounds settled") { rig.session.refreshSettled }
        try #require(rig.announcer.isOpen, "the socket stood, else the case measures nothing")
        let asked = await asked(rig.transport) { await rig.session.refresh(by: Self.pull) }
        #expect(asked.fetches == 0 && asked.listings == 0, "the pull read while the socket carried: \(asked)")
    }

    @Test("the transition: carrying, the pull reads nothing; the socket dies, the next pull reads everything")
    func thePullReadsAgainAfterTheSocketDied() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        await rig.session.refresh(by: "start")
        await eventually("the rounds settled") { rig.session.refreshSettled }
        try #require(rig.announcer.isOpen, "the socket stood, else the case measures nothing")
        let carrying = await asked(rig.transport) { await rig.session.refresh(by: Self.pull) }
        #expect(carrying.fetches == 0 && carrying.listings == 0, "the pull read while the socket carried: \(carrying)")
        try foreignStand(rig.transport)
        rig.announcer.drop()
        rig.clock.now += 30
        let fetchesBefore = rig.transport.fetches.count
        await rig.session.refresh(by: Self.pull)
        let fetched = Array(rig.transport.fetches.dropFirst(fetchesBefore))
        #expect(!fetched.isEmpty && Set(fetched).count == fetched.count, "the pull after the drop read \(fetched)")
        #expect(rig.session.stands["rss:b:2"] == [300, 7_000], "what the other device wrote while the socket was dead is not here")
        #expect(rig.announcer.isOpen, "the pull did not open the socket again")
    }

    @Test("a kind the socket does not announce is read at every pull")
    func anUnannouncedKindIsStillRead() async throws {
        let rig = rig(announcedKinds: [MaerSyncSession.claimKind])
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        await rig.session.refresh(by: "start")
        await eventually("the rounds settled") { rig.session.refreshSettled }
        try #require(rig.announcer.isOpen, "the socket stood, else the case measures nothing")
        try foreignStand(rig.transport)
        await rig.session.refresh(by: Self.pull)
        #expect(rig.session.stands["rss:b:2"] == [300, 7_000], "a kind outside the announced ones was not read at the pull")
    }

    @Test("a silent socket at the pull is dropped and the round reads everything, once")
    func aSilentSocketAtThePullIsDroppedAndRead() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        await rig.session.refresh(by: "start")
        await eventually("the rounds settled") { rig.session.refreshSettled }
        try #require(rig.announcer.isOpen, "the socket stood, else the case measures nothing")
        rig.session.writeClaim(PlaybackClaim(deviceId: "dev-a", itemId: "rss:a:1", t: 1, position: 10, deviceName: "A"),
                               by: "tick")
        await eventually("the claim went out") { rig.transport.writes.contains { $0.kind == MaerSyncSession.claimKind } }
        await eventually("the rounds settled") { rig.session.refreshSettled }
        try foreignStand(rig.transport)
        rig.clock.now += 11
        let closesBefore = rig.announcer.closes
        let fetchesBefore = rig.transport.fetches.count
        await rig.session.refresh(by: Self.pull)
        await eventually("the rounds settled") { rig.session.refreshSettled }
        let fetched = Array(rig.transport.fetches.dropFirst(fetchesBefore))
        #expect(rig.announcer.closes == closesBefore + 1, "the silent socket was not dropped")
        #expect(!fetched.isEmpty && Set(fetched).count == fetched.count, "the round read \(fetched)")
        #expect(rig.session.stands["rss:b:2"] == [300, 7_000])
    }

    @Test("other occasions read as before while the socket carries: the start, the return to the foreground, a path")
    func otherOccasionsReadAsBefore() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        await rig.session.refresh(by: "start")
        await eventually("the rounds settled") { rig.session.refreshSettled }
        try #require(rig.announcer.isOpen, "the socket stood, else the case measures nothing")
        for occasion in ["scene active", "occasion", "start"] {
            let asked = await asked(rig.transport) { await rig.session.refresh(by: occasion) }
            #expect(asked.fetches > 0 || asked.listings > 0, "\(occasion) read nothing: \(asked)")
        }
    }

    /// The measure of row 32 (6 fetches and 6 listings a minute while the
    /// socket carried), as a fence: a minute of pulls every 30 seconds
    /// against a carrying socket asks the service for nothing.
    @Test("Fence: a minute of pulls against a carrying socket fetches and lists nothing")
    func aMinuteOfCarryingPullsAsksNothing() async throws {
        let rig = rig()
        defer { UserDefaults().removePersistentDomain(forName: rig.suite) }
        await rig.session.refresh(by: "start")
        await eventually("the rounds settled") { rig.session.refreshSettled }
        try #require(rig.announcer.isOpen, "the socket stood, else the case measures nothing")
        let asked = await asked(rig.transport) {
            for _ in 0..<2 {
                rig.clock.now += 30
                await rig.session.refresh(by: Self.pull)
            }
        }
        #expect(asked.fetches == 0 && asked.listings == 0, "a minute of pulls asked \(asked)")
        #expect(rig.announcer.isOpen, "the socket carried through the minute")
    }
}
#endif
