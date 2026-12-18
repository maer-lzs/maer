// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A family with scopes (claims, statistics, the feed block) holds one
/// document per device; this device writes only its own scope and never
/// fetches it. A foreign document in a form newer than this build reads
/// counts as none: its fields may still decode and then mean something
/// else. Its version is noted, so the same document is not fetched again
/// each round; the next write of that device in a readable form is taken.
/// The families without scopes check the form in `takesForm` already.
@MainActor
struct MaerSyncScopedFormTests {
    typealias FakeTransport = MaerSyncCarrierTests.FakeTransport

    private func session(_ transport: FakeTransport, defaults: UserDefaults) -> MaerSyncSession {
        let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")
        return MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                               access: { access }, deviceId: { "dev-a" }, defaults: defaults)
    }

    private func suite() -> (UserDefaults, String) {
        let name = "scoped-form-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private let claim = PlaybackClaim(deviceId: "dev-b", itemId: "rss:f:ep", t: 5_000, playAt: 5_000)

    @Test("a foreign claim in a newer form counts as none")
    func aNewerClaimCountsAsNone() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let session = session(transport, defaults: defaults)
        let carrier = MaerSyncClaimCarrier(session: session)
        carrier.start {}
        transport.foreignWrite(kind: MaerSyncSession.claimKind, scope: "dev-b", body: try MaerSyncClaimWire.encode(claim), format: 2)
        await session.refresh(by: "witness")
        #expect(carrier.claims().isEmpty)
    }

    @Test("a device that writes its claim in a newer form loses the older one, is not fetched again, and comes back in a readable form")
    func aClaimTurnsNewerAndBack() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let session = session(transport, defaults: defaults)
        let carrier = MaerSyncClaimCarrier(session: session)
        carrier.start {}
        transport.foreignWrite(kind: MaerSyncSession.claimKind, scope: "dev-b", body: try MaerSyncClaimWire.encode(claim))
        await session.refresh(by: "witness")
        #expect(carrier.claims() == [claim], "the precondition: a claim in the own form is taken")

        // The rounds read the listing: none is the pull, which reads nothing
        // the socket announces while it carries, and this socket never announces.
        transport.foreignWrite(kind: MaerSyncSession.claimKind, scope: "dev-b", body: try MaerSyncClaimWire.encode(claim), format: 2)
        await session.refresh(by: "witness")
        #expect(carrier.claims().isEmpty, "the older claim of a device that writes newer is gone")

        // Only the claim scope of dev-b counts: a round fetches the
        // families without scopes as well.
        let scopeKey = FakeTransport.key(MaerSyncSession.claimKind, "dev-b")
        let fetches = transport.fetches.filter { $0 == scopeKey }.count
        await session.refresh(by: "witness")
        #expect(transport.fetches.filter { $0 == scopeKey }.count == fetches, "the same newer document is fetched again")

        let later = PlaybackClaim(deviceId: "dev-b", itemId: "rss:f:ep2", t: 6_000, playAt: 6_000)
        transport.foreignWrite(kind: MaerSyncSession.claimKind, scope: "dev-b", body: try MaerSyncClaimWire.encode(later))
        await session.refresh(by: "witness")
        #expect(carrier.claims() == [later], "a readable form is taken again")
    }

    @Test("a foreign statistics pot in a newer form counts as none")
    func aNewerPotCountsAsNone() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let session = session(transport, defaults: defaults)
        let carrier = MaerSyncStatsCarrier(session: session)
        carrier.start {}
        let foreign = ListeningStatsData(secondsPerDay: ["2026-09-09": 60], secondsPerItem: ["rss:s:e": 7])
        transport.foreignWrite(kind: MaerSyncSession.statsKind, scope: "dev-b", body: try MaerSyncStatsWire.encode(foreign), format: 2)
        await session.refresh(by: "witness")
        #expect(carrier.pots()["dev-b"] == nil)
    }

    @Test("a foreign document in the own form or an older one is taken as before")
    func theOwnAndAnOlderFormAreTaken() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let session = session(transport, defaults: defaults)
        let carrier = MaerSyncClaimCarrier(session: session)
        carrier.start {}
        transport.foreignWrite(kind: MaerSyncSession.claimKind, scope: "dev-b", body: try MaerSyncClaimWire.encode(claim), format: 0)
        await session.refresh(by: "witness")
        #expect(carrier.claims() == [claim])
    }

    @Test("the scoped take asks the form before it keeps the body", .needsTheSources)
    func theTakeAsksTheForm() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/MaerSyncCarriers.swift"))
        let start = try #require(text.range(of: "    private func take(_ family: ScopedFamily, scope: String, by caller: String) async -> Bool {"))
        let body = text[start.upperBound...].prefix(2_400)
        let asks = try #require(body.range(of: "MaerSyncFormatHold.rests(own:"), "the scoped take does not ask the form")
        let keeps = try #require(body.range(of: "family.bodies[scope] = document.body"))
        #expect(asks.lowerBound < keeps.lowerBound)
    }

    // MARK: - The own scope

    /// The statistics read their own scope too: once on the first read, and
    /// before a write over a moved version. There a document in a newer form
    /// is no foreign one to skip: a newer build of this device wrote it, and
    /// a write in the older form would replace it. The kind rests, as after
    /// a refusal at a newer form, and writes nothing.
    private let pot = ListeningStatsData(secondsPerDay: ["2026-09-09": 60], secondsPerItem: ["rss:s:e": 7])

    @Test("the own statistics in a newer form at the first read: the kind rests and writes nothing")
    func theOwnPotInANewerFormRests() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let session = session(transport, defaults: defaults)
        let carrier = MaerSyncStatsCarrier(session: session)
        carrier.start {}
        transport.foreignWrite(kind: MaerSyncSession.statsKind, scope: "dev-a", body: try MaerSyncStatsWire.encode(pot), format: 2)
        await session.refresh(by: "witness")
        #expect(session.formatHolds[MaerSyncSession.statsKind] == 2, "the kind does not rest")
        carrier.publish(pot, deviceId: "dev-a", by: "witness")
        await session.refresh(by: "tick")
        #expect(transport.writes.filter { $0.kind == MaerSyncSession.statsKind }.isEmpty, "a write in the older form replaced the newer one")
    }

    @Test("the own statistics turn newer under a write: the kind rests and the write is not repeated")
    func theOwnPotTurnsNewerUnderAWrite() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        let session = session(transport, defaults: defaults)
        let carrier = MaerSyncStatsCarrier(session: session)
        carrier.start {}
        carrier.publish(pot, deviceId: "dev-a", by: "witness")
        await session.refresh(by: "witness")
        let first = transport.writes.filter { $0.kind == MaerSyncSession.statsKind }.count
        #expect(first == 1, "the precondition: the own pot was written once")
        transport.foreignWrite(kind: MaerSyncSession.statsKind, scope: "dev-a", body: try MaerSyncStatsWire.encode(pot), format: 2)
        let grown = ListeningStatsData(secondsPerDay: ["2026-09-09": 120], secondsPerItem: ["rss:s:e": 14])
        carrier.publish(grown, deviceId: "dev-a", by: "tick")
        await session.refresh(by: "tick")
        #expect(session.formatHolds[MaerSyncSession.statsKind] == 2, "the kind does not rest")
        let stored = transport.documents[FakeTransport.key(MaerSyncSession.statsKind, "dev-a")]
        #expect(stored?.format == 2, "the newer pot was replaced in the older form")
    }

    @Test("the scoped take tells the own scope from a foreign one", .needsTheSources)
    func theTakeTellsTheOwnScope() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/MaerSyncCarriers.swift"))
        let start = try #require(text.range(of: "    private func take(_ family: ScopedFamily, scope: String, by caller: String) async -> Bool {"))
        let body = text[start.upperBound...].prefix(2_400)
        #expect(body.contains("scope == deviceId()"), "the take does not tell the own scope")
        #expect(body.contains("rests[family.kind] = MaerSyncRest("), "the own scope in a newer form does not rest")
    }
}
#endif
