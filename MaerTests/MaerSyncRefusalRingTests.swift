// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// An open page hears when a kind begins and ends to rest, not only when
/// the refusal changes: at its last ring it reads whether the refusal waits
/// for an update as the session holds it now.
@MainActor
struct MaerSyncRefusalRingTests {
    typealias FakeTransport = MaerSyncCarrierTests.FakeTransport
    private let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")
    private let newerForm = "written at a newer format"

    /// What an open page read at each ring.
    final class Page {
        var heard: [Bool] = []
    }

    private func suite() -> (UserDefaults, String) {
        let name = "refusal-ring-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func session(_ transport: FakeTransport, defaults: UserDefaults) -> MaerSyncSession {
        MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                        access: { access }, deviceId: { "dev-a" }, defaults: defaults)
    }

    private func open(_ s: MaerSyncSession) -> Page {
        let page = Page()
        s.onRefusalChange = { [unowned s] in page.heard.append(s.refusalWaitsForUpdate) }
        return page
    }

    private func newerStands(_ transport: FakeTransport) throws {
        transport.documents[FakeTransport.key(MaerSyncSession.standsKind, "")] =
            .init(body: try MaerSyncStandsWire.encode(["rss:x:1": [5, 500]]), format: MaerSyncStandsWire.format + 1, version: 1)
    }

    // MARK: - The rest rings

    @Test("the stands begin to rest: at its last ring the open page reads that the refusal waits for an update")
    func theStandsRingWhenTheyRest() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        try newerStands(transport)
        transport.refuseEveryWrite = newerForm
        let s = session(transport, defaults: defaults)
        let page = open(s)
        let carrier = MaerSyncStandCarrier(session: s)
        carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        #expect(s.refusalWaitsForUpdate, "the precondition: the stands rest and the refusal waits")
        #expect(page.heard.last == true, "the page last read: \(page.heard)")
    }

    @Test("the playlists begin to rest: the page hears it")
    func thePlaylistsRingWhenTheyRest() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        transport.documents[FakeTransport.key(MaerSyncSession.playlistsKind, "")] =
            .init(body: Data("later".utf8), format: MaerSyncPlaylistWire.format + 1, version: 1)
        transport.refuseEveryWrite = newerForm
        let s = session(transport, defaults: defaults)
        let page = open(s)
        s.writePlaylists(Data("own".utf8), by: "witness")
        await s.refresh(by: "witness")
        #expect(s.refusalWaitsForUpdate, "the precondition: the playlists rest")
        #expect(page.heard.last == true, "the page last read: \(page.heard)")
    }

    @Test("the choices begin to rest: the page hears it")
    func theChoicesRingWhenTheyRest() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        transport.documents[FakeTransport.key(MaerSyncSession.choicesKind, "")] =
            .init(body: Data("later".utf8), format: MaerSyncChoiceWire.format + 1, version: 1)
        transport.refuseEveryWrite = newerForm
        let s = session(transport, defaults: defaults)
        let page = open(s)
        s.writeChoices(Data("own".utf8), by: "witness")
        await s.refresh(by: "witness")
        #expect(s.refusalWaitsForUpdate, "the precondition: the choices rest")
        #expect(page.heard.last == true, "the page last read: \(page.heard)")
    }

    @Test("a family with a scope begins to rest: the page hears it")
    func aScopedFamilyRingsWhenItRests() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        transport.documents[FakeTransport.key(MaerSyncSession.statsKind, "dev-a")] =
            .init(body: Data("later".utf8), format: MaerSyncStatsWire.format + 1, version: 1)
        transport.refuseEveryWrite = newerForm
        let s = session(transport, defaults: defaults)
        let page = open(s)
        s.writeStats(Data("own".utf8), deviceId: "dev-a", by: "witness")
        await s.refresh(by: "witness")
        #expect(s.refusalWaitsForUpdate, "the precondition: the statistics rest")
        #expect(page.heard.last == true, "the page last read: \(page.heard)")
    }

    @Test("the rest ends: the page hears it and reads that the refusal tries again")
    func theEndOfTheRestRings() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        try newerStands(transport)
        transport.refuseEveryWrite = newerForm
        let s = session(transport, defaults: defaults)
        let carrier = MaerSyncStandCarrier(session: s)
        carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        try #require(s.formatHolds[MaerSyncSession.standsKind] != nil, "the precondition: the stands rest")
        let page = open(s)
        transport.documents[FakeTransport.key(MaerSyncSession.standsKind, "")] =
            .init(body: try MaerSyncStandsWire.encode(["rss:x:1": [5, 500]]), format: MaerSyncStandsWire.format, version: 2)
        await carrier.refresh(by: "witness")
        #expect(s.formatHolds.isEmpty, "the precondition: the rest ended")
        #expect(page.heard.last == false, "the page did not hear the end of the rest: \(page.heard)")
    }

    @Test("Fence: the rests are written only where a change rings the page", .needsTheSources)
    func theRestsRingInOnePlace() throws {
        let source = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/MaerSyncCarriers.swift"))
        let declaration = try #require(source.range(of: "private var rests: [String: MaerSyncRest] = [:]"),
                                       "the declaration of the rests")
        let after = source[declaration.upperBound...].prefix(200)
        #expect(after.contains("didSet") && after.contains("onRefusalChange?()"),
                "a change of the rests does not ring the page")
    }

    // MARK: - What must keep working

    @Test("the refusal of a shrink rings, and the page reads that it tries again")
    func aShrinkRefusalRings() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        transport.refuseEveryWrite = "shrank below the floor"
        let s = session(transport, defaults: defaults)
        let page = open(s)
        let carrier = MaerSyncStandCarrier(session: s)
        carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        #expect(s.lastRefusal?.kind == MaerSyncSession.standsKind, "the precondition: the write was refused")
        #expect(!page.heard.isEmpty, "the page did not hear the refusal")
        #expect(page.heard.allSatisfy { !$0 }, "a shrink refusal read as waiting: \(page.heard)")
    }

    @Test("a write that lands after a refusal clears it and rings")
    func aLandingWriteClearsAndRings() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        transport.refuseEveryWrite = "shrank below the floor"
        let s = session(transport, defaults: defaults)
        let carrier = MaerSyncStandCarrier(session: s)
        carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        try #require(s.lastRefusal != nil, "the precondition: the write was refused")
        let page = open(s)
        transport.refuseEveryWrite = nil
        carrier.write(upserts: ["rss:a:2": [100, 2_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        #expect(s.lastRefusal == nil, "the landed write left the refusal")
        #expect(page.heard.last == false, "the page did not hear the cleared refusal: \(page.heard)")
    }

    @Test("an occasion while the kind rests changes nothing and does not ring")
    func anOccasionWhileRestingIsQuiet() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        try newerStands(transport)
        transport.refuseEveryWrite = newerForm
        let s = session(transport, defaults: defaults)
        let carrier = MaerSyncStandCarrier(session: s)
        carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        try #require(s.formatHolds[MaerSyncSession.standsKind] != nil, "the precondition: the stands rest")
        let page = open(s)
        for i in 0..<3 {
            carrier.write(upserts: ["rss:a:\(i + 2)": [Double(i), 2_000]], removing: [], by: "witness")
            await carrier.refresh(by: "witness")
        }
        #expect(page.heard.isEmpty, "an occasion while resting rang the page: \(page.heard)")
    }

    @Test("a closed page hears nothing, and a refusal without it goes as before")
    func aClosedPageBreaksNothing() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = FakeTransport()
        try newerStands(transport)
        transport.refuseEveryWrite = newerForm
        let s = session(transport, defaults: defaults)
        s.onRefusalChange = nil
        let carrier = MaerSyncStandCarrier(session: s)
        carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        #expect(s.formatHolds[MaerSyncSession.standsKind] != nil)
        #expect(s.refusalWaitsForUpdate)
    }
}
#endif
