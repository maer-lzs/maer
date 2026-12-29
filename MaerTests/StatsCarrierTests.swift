// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The statistics travel through a carrier; the rule (sum on read, skip
/// the own mirror) does not. The key-value carrier keeps the old key per
/// device and the ceiling; the service carrier writes one document per
/// device with no ceiling; the factory chooses by the access, like the
/// pot's and the claim's. And the caps are the ceiling's, not the pot's.
@MainActor
struct StatsCarrierTests {
    private let pot = ListeningStatsData(secondsPerDay: ["2026-09-10": 600],
                                         secondsPerItem: ["radio:a": 500, "rss:show:ep": 100])

    @Test("the key carrier: one key per device, only the own one is written, all are read")
    func keyValueCarrierKeepsOneKeyPerDevice() throws {
        let store = InMemoryCloudStore()
        let carrier = KeyValueStatsCarrier(store: store)
        #expect(carrier.name == "kvs")
        #expect(carrier.hasRoomLimit, "one megabyte for everything")
        carrier.publish(pot, deviceId: "dev-a", by: "witness")
        #expect(store.dictionaryRepresentation.keys.sorted() == [ListeningStatsSync.key(forDeviceId: "dev-a")])
        // Another device's pot, written the way an older build writes it.
        let foreign = ListeningStatsData(secondsPerDay: ["2026-09-09": 60], secondsPerItem: [:])
        store.set(try JSONEncoder().encode(foreign), forKey: ListeningStatsSync.key(forDeviceId: "dev-b"))
        store.set(Data("nonsense".utf8), forKey: ListeningStatsSync.key(forDeviceId: "dev-broken"))
        let pots = carrier.pots()
        #expect(pots.keys.sorted() == ["dev-a", "dev-b"], "an unreadable pot counts as none")
        #expect(pots["dev-a"] == pot)
        #expect(pots["dev-b"] == foreign)
    }

    @Test("the service carrier: one document per device, foreign pots through the list, no ceiling")
    func serviceCarrierWritesOneDocumentPerDevice() async throws {
        let name = "stats-carrier-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = MaerSyncCarrierTests.FakeTransport()
        let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { access }, deviceId: { "dev-a" }, defaults: defaults)
        let carrier = MaerSyncStatsCarrier(session: session)
        #expect(!carrier.hasRoomLimit, "the service has no ceiling")
        var woken = 0
        carrier.start { woken += 1 }

        carrier.publish(pot, deviceId: "dev-a", by: "witness")
        await session.refresh(by: "witness")
        let writes = transport.writes.filter { $0.kind == MaerSyncSession.statsKind }
        #expect(writes.map(\.scope) == ["dev-a"])
        #expect(writes.first?.declared == false, "a pot only grows; a shrink there is a fault to show")
        let stored = try #require(transport.documents[MaerSyncCarrierTests.FakeTransport.key(MaerSyncSession.statsKind, "dev-a")])
        #expect(MaerSyncStatsWire.decode(stored.body) == pot)

        // Another device's pot appears in the listing and is fetched.
        let foreign = ListeningStatsData(secondsPerDay: ["2026-09-09": 60], secondsPerItem: ["rss:s:e": 7])
        transport.foreignWrite(kind: MaerSyncSession.statsKind, scope: "dev-b", body: try MaerSyncStatsWire.encode(foreign))
        await session.refresh(by: "tick")
        #expect(carrier.pots()["dev-b"] == foreign)
        #expect(carrier.pots()["dev-a"] == pot, "the own pot is held too; the rule skips it")
        #expect(woken >= 1)

        // The claim family is untouched by the stats family.
        #expect(session.claims.isEmpty)
    }

    /// How many of the lines name a device whose pot did not read.
    private func unread(_ device: String, in lines: [String]) -> Int {
        lines.filter { $0.contains("device=\(PodcastIdentity.stableHash(device))") }.count
    }

    @Test("a pot of another device that does not read says so where it arrives, on every carrier")
    func anUnreadablePotIsSaid() async throws {
        let since = Date(), nonsense = Data("nonsense".utf8)
        let device = { "dev-broken-\(UUID().uuidString)" }

        let store = InMemoryCloudStore(), onTheKeys = device()
        store.set(nonsense, forKey: ListeningStatsSync.key(forDeviceId: onTheKeys))
        #expect(KeyValueStatsCarrier(store: store).pots().isEmpty)

        let name = "stats-unread-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = CloudKitStatsCarrierTests.FakeZone(), inTheCloud = device()
        zone.foreignWrite(CloudStatsRecord(deviceId: inTheCloud, payload: nonsense, t: 1))
        let cloud = CloudKitStatsCarrier(database: zone, fallback: KeyValueStatsCarrier(store: InMemoryCloudStore()), defaults: defaults)
        for _ in 0..<2 {
            await cloud.refresh(by: "witness")
            #expect(cloud.pots().isEmpty)
        }

        let transport = MaerSyncCarrierTests.FakeTransport(), atTheService = device()
        let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { access }, deviceId: { "dev-a" }, defaults: defaults)
        let service = MaerSyncStatsCarrier(session: session)
        service.start {}
        transport.foreignWrite(kind: MaerSyncSession.statsKind, scope: atTheService, body: nonsense)
        for _ in 0..<2 {
            await session.refresh(by: "witness")
            #expect(service.pots().isEmpty)
        }

        let lines = try AppLogLines.library(since: since, prefix: "STATS pot not readable")
        #expect(unread(onTheKeys, in: lines) == 1, "the key-value store")
        #expect(unread(inTheCloud, in: lines) == 1, "CloudKit, once for what arrived once")
        #expect(unread(atTheService, in: lines) == 1, "Mär Sync, once for what arrived once")
    }

    @Test("the factory puts the statistics on the service as soon as an access exists, and otherwise on the key")
    func theFactoryChoosesByAccess() {
        let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")
        #expect(StatsCarriers.make(access: access) is MaerSyncStatsCarrier)
        #expect(StatsCarriers.make(access: nil) is KeyValueStatsCarrier)
    }

    @Test("the pot travels as its own JSON with sorted keys; what is unreadable is no pot")
    func theStatsWire() throws {
        let bytes = try MaerSyncStatsWire.encode(pot)
        #expect(try MaerSyncStatsWire.encode(pot) == bytes)
        #expect(MaerSyncStatsWire.decode(bytes) == pot)
        #expect(MaerSyncStatsWire.decode(Data("nonsense".utf8)) == nil)
        // A pot from a build before the item dimension still reads.
        #expect(MaerSyncStatsWire.decode(Data("{\"secondsPerDay\":{\"2026-01-01\":5}}".utf8))
                == ListeningStatsData(secondsPerDay: ["2026-01-01": 5], secondsPerItem: [:]))
    }

    @Test("the caps belong to the ceiling: what travels and what stays is decided by the carrier")
    func theCapsBelongToTheCeiling() {
        // On the key-value store only the live items travel and the item
        // pot is capped; the rules themselves are unchanged.
        let published = ListeningStatsSync.publishable(pot)
        #expect(published.secondsPerItem.keys.sorted() == ["radio:a"])
        var many: [String: Int] = [:]
        for index in 0..<600 { many["radio:\(index)"] = index }
        #expect(ListeningStatsSync.cappedItems(many, limit: ListeningStatsSync.itemPotCap).count == 500)
        // The cap sits where the pot is PUBLISHED, so the ceiling shapes
        // what travels and never the file (the store writes the pot whole).
        let capped = ListeningStatsSync.publishable(ListeningStatsData(secondsPerItem: many),
                                                    itemCap: ListeningStatsSync.itemPotCap)
        #expect(capped.secondsPerItem.count == 500, "publishing caps the live items")
        #expect(ListeningStatsSync.publishable(ListeningStatsData(secondsPerItem: many)).secondsPerItem.count == 600,
                "without a ceiling nothing is capped")
        // On a carrier with room the whole pot is what travels: nothing is
        // filtered, nothing capped. The store asks the carrier, not a
        // constant; the two carriers answer differently.
        #expect(KeyValueStatsCarrier(store: InMemoryCloudStore()).hasRoomLimit)
        let name = "stats-room-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let session = MaerSyncSession(transport: MaerSyncCarrierTests.FakeTransport(),
                                      announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { nil }, deviceId: { "dev-a" }, defaults: defaults)
        #expect(!MaerSyncStatsCarrier(session: session).hasRoomLimit)
    }
}
#endif
