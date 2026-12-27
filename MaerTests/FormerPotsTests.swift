// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The rule for rows that a backup brought under another device id, alone.
struct FormerPotsTests {
    /// Numbers that come the same at every run.
    private struct Draw {
        var state: UInt64
        mutating func below(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
    }

    private struct Rows {
        var stock = ListeningStatsData()
        var note = FormerPots()
    }

    /// Phones, their backups and the far side. A phone keeps its id for life;
    /// a backup of any phone can be laid onto any other.
    private struct World {
        var phones = [Rows](repeating: Rows(), count: 4)
        var backups: [Rows] = []
        var far: [String: ListeningStatsData] = [:]
        /// All that was ever heard, on any phone.
        var heard = ListeningStatsData()

        static func id(_ phone: Int) -> String { "phone-\(phone)" }

        mutating func hear(_ phone: Int, _ seconds: Int, day: String, title: String) {
            let part = ListeningStatsData(secondsPerDay: [day: seconds], secondsPerItem: [title: seconds])
            phones[phone].stock = ListeningStatsSync.combined(phones[phone].stock, part, ListeningStatsSync.adding)
            heard = ListeningStatsSync.combined(heard, part, ListeningStatsSync.adding)
        }

        /// The steps of a start and a publish: the id is settled, the own pot
        /// read, then the own goes out, and those nothing stands for.
        mutating func meets(_ phone: Int) {
            let id = Self.id(phone)
            var rows = phones[phone]
            rows.note = rows.note.settled(stock: rows.stock, under: id)
            if let own = far[id] {
                rows.stock = ListeningStatsSync.combined(
                    rows.stock, ListeningStatsSync.combined(own, rows.note.sum, ListeningStatsSync.adding), max)
            }
            far[id] = rows.note.own(of: rows.stock)
            far.merge(rows.note.unsent(there: far)) { there, _ in there }
            phones[phone] = rows
        }

        func shown(_ phone: Int) -> ListeningStatsData {
            let rows = phones[phone]
            return ListeningStatsSync.merged(local: rows.note.own(of: rows.stock), ownDeviceId: Self.id(phone),
                                             foreign: rows.note.shown(over: far))
        }
    }

    private static func total(_ pot: ListeningStatsData) -> Int { pot.secondsPerDay.values.reduce(0, +) }

    /// A phone that is wiped for a backup sent all it had just before: what
    /// was never sent and is wiped is gone, with or without this rule.
    @Test("four hundred courses of listening, backups and phones set up from them: every heard second counts once, and no number sinks")
    func everySecondOnce() {
        for seed in 1...400 {
            var draw = Draw(state: UInt64(seed)), world = World()
            for phone in world.phones.indices { world.meets(phone) }
            for step in 0..<40 {
                let phone = draw.below(world.phones.count)
                let before = world.phones.indices.map { Self.total(world.shown($0)) }
                var wiped: Int?
                switch draw.below(6) {
                case 0, 1, 2: world.hear(phone, 1 + draw.below(50), day: "d\(draw.below(3))", title: "t\(draw.below(3))")
                case 3: world.meets(phone)
                case 4: world.backups.append(world.phones[phone])
                default:
                    guard !world.backups.isEmpty else { continue }
                    world.meets(phone)
                    world.phones[phone] = world.backups[draw.below(world.backups.count)]
                    world.meets(phone)
                    wiped = phone
                }
                for each in world.phones.indices {
                    let now = Self.total(world.shown(each))
                    #expect(now >= before[each] || each == wiped, "seed \(seed) step \(step): phone \(each) sinks from \(before[each]) to \(now)")
                    #expect(now <= Self.total(world.heard), "seed \(seed) step \(step): phone \(each) counts \(now) of \(Self.total(world.heard))")
                }
            }
            for phone in world.phones.indices { world.meets(phone) }
            for phone in world.phones.indices {
                #expect(world.shown(phone) == world.heard, "seed \(seed): phone \(phone) shows \(world.shown(phone)) of \(world.heard)")
            }
            // A build without the rule adds up the pots as they stand.
            #expect(ListeningStatsSync.merged(local: ListeningStatsData(), ownDeviceId: "reader", foreign: world.far) == world.heard,
                    "seed \(seed): an earlier build reads another sum")
        }
    }

    @Test("no noted id leaves the stock to the id of now, as it always was")
    func withoutANote() {
        let stock = ListeningStatsData(secondsPerDay: ["d": 5], secondsPerItem: ["t": 5])
        let note = FormerPots().settled(stock: stock, under: "B")
        #expect(note == FormerPots(countedUnder: "B") && note.own(of: stock) == stock)
    }

    @Test("a pot goes out only where nothing stands under its id, and is never empty")
    func onlyWhereNothingStands() {
        let held = ListeningStatsData(secondsPerDay: ["d": 5], secondsPerItem: ["radio:rb:a": 3, "rss:f:e": 2])
        let note = FormerPots(countedUnder: "C", pots: ["A": held, "B": ListeningStatsData()])
        #expect(note.unsent(there: [:]) == ["A": held])
        let less = ListeningStatsData(secondsPerDay: ["d": 1])
        #expect(note.unsent(there: ["A": less]).isEmpty, "the pot of a device that may be in use")
        #expect(note.shown(over: ["A": less])["A"] == held)
    }

    @Test("what the first start without an id found is the pot of the id before, whatever came on top until the next one")
    func theStockBeforeTheId() {
        let (found, later) = (ListeningStatsData(secondsPerDay: ["d": 100]), ListeningStatsData(secondsPerDay: ["d": 105]))
        let waits = FormerPots(countedUnder: "A", stockBeforeId: found)
        let next = waits.settled(stock: later, under: "B")
        #expect(next == FormerPots(countedUnder: "B", pots: ["A": found]))
        #expect(next.own(of: later).secondsPerDay == ["d": 5])
        #expect(waits.settled(stock: later, under: "A") == FormerPots(countedUnder: "A"), "the id came back as it was")
    }
}

/// The pot of a device under titles this device does not have yet.
struct HeldPotTitlesTests {
    @Test("a pot whose days this device holds whole is not added once more, whatever it calls the titles")
    func otherTitles() {
        let own = ListeningStatsData(secondsPerDay: ["d": 100], secondsPerItem: ["sub:song:old": 100])
        let pot = ListeningStatsData(secondsPerDay: ["d": 100], secondsPerItem: ["sub:song:new": 100])
        #expect(ListeningStatsSync.addedHeldPot(own: own, pot: pot) == nil)
        let further = ListeningStatsData(secondsPerDay: ["d": 100, "e": 7], secondsPerItem: ["sub:song:new": 107])
        #expect(ListeningStatsSync.addedHeldPot(own: own, pot: further)?.secondsPerDay == ["d": 200, "e": 7])
    }
}

/// The pot of an id before over the carriers: beside the own pot, only
/// where none stands, and not at all where the far side cannot say so.
@MainActor
@Suite(.ownStores)
struct FormerPotCarrierTests {
    private static let own = ListeningStatsData(secondsPerDay: ["d": 5], secondsPerItem: ["rss:f:own": 5])
    private static let former = ListeningStatsData(secondsPerDay: ["d": 100], secondsPerItem: ["rss:f:old": 100])
    private static let later = Data("{\"secondsPerDay\":7}".utf8)

    private func service(_ transport: MaerSyncCarrierTests.FakeTransport, _ defaults: UserDefaults) -> (MaerSyncSession, MaerSyncStatsCarrier) {
        let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { access }, deviceId: { "B" }, defaults: defaults)
        return (session, MaerSyncStatsCarrier(session: session))
    }

    @Test("Mär Sync: the pot of the id before goes out beside the own one where none stands, and never over one that does")
    func theService() async throws {
        let transport = MaerSyncCarrierTests.FakeTransport()
        let (session, carrier) = service(transport, AppStorageKeys.store)
        carrier.start {}
        await session.refresh(by: "witness")
        carrier.publish(Self.own, deviceId: "B", by: "witness")
        carrier.publishFormer(Self.former, deviceId: "A", by: "witness")
        let (mine, before) = (MaerSyncCarrierTests.FakeTransport.key(MaerSyncSession.statsKind, "B"),
                              MaerSyncCarrierTests.FakeTransport.key(MaerSyncSession.statsKind, "A"))
        await eventually("both stand at the service") { transport.documents[mine] != nil && transport.documents[before] != nil }
        #expect(transport.documents[before].flatMap { MaerSyncStatsWire.decode($0.body) } == Self.former)
        #expect(transport.documents[mine].flatMap { MaerSyncStatsWire.decode($0.body) } == Self.own)
        await eventually("the carrier holds it") { carrier.pots()["A"] == Self.former }

        // The old phone writes on, and this one asks once more, before and after it read that.
        let further = ListeningStatsData(secondsPerDay: ["d": 130], secondsPerItem: ["rss:f:old": 130])
        _ = transport.foreignWrite(kind: MaerSyncSession.statsKind, scope: "A", body: try MaerSyncStatsWire.encode(further))
        carrier.publishFormer(Self.former, deviceId: "A", by: "witness")
        await session.refresh(by: "witness")
        #expect(carrier.pots()["A"] == further)
        carrier.publishFormer(Self.former, deviceId: "A", by: "witness")
        await session.refresh(by: "witness")
        #expect(transport.documents[before].flatMap { MaerSyncStatsWire.decode($0.body) } == further, "it went over the later time")
    }

    @Test("Mär Sync: a pot that came since the listing stays, and is read")
    func theServiceMovedOn() async throws {
        let transport = MaerSyncCarrierTests.FakeTransport()
        let (session, carrier) = service(transport, AppStorageKeys.store)
        carrier.start {}
        await session.refresh(by: "witness")
        _ = transport.foreignWrite(kind: MaerSyncSession.statsKind, scope: "A", body: try MaerSyncStatsWire.encode(Self.own))
        carrier.publishFormer(Self.former, deviceId: "A", by: "witness")
        await eventually("the pot there is read") { carrier.pots()["A"] == Self.own }
        #expect(transport.documents[MaerSyncCarrierTests.FakeTransport.key(MaerSyncSession.statsKind, "A")]
            .flatMap { MaerSyncStatsWire.decode($0.body) } == Self.own)
    }

    @Test("CloudKit: the pot of the id before goes out beside the own one")
    func theCloud() async throws {
        let zone = CloudKitStatsCarrierTests.FakeZone()
        let carrier = CloudKitStatsCarrier(database: zone, fallback: KeyValueStatsCarrier(store: InMemoryCloudStore()),
                                           defaults: AppStorageKeys.store)
        await carrier.refresh(by: "witness")
        carrier.publish(Self.own, deviceId: "B", by: "witness")
        carrier.publishFormer(Self.former, deviceId: "A", by: "witness")
        await eventually("both stand in the zone") { zone.records["A"] != nil && zone.records["B"] != nil }
        #expect(zone.records["A"].flatMap { MaerSyncStatsWire.decode($0.record.payload) } == Self.former)
        #expect(zone.records["B"].flatMap { MaerSyncStatsWire.decode($0.record.payload) } == Self.own)
        await carrier.refresh(by: "witness")
        #expect(carrier.pots()["A"] == Self.former)
    }

    @Test("a pot there that does not read is never replaced by the one from before", arguments: ["service", "cloud", "key value"])
    func whatDoesNotReadStays(over way: String) async throws {
        let transport = MaerSyncCarrierTests.FakeTransport(), zone = CloudKitStatsCarrierTests.FakeZone(), store = InMemoryCloudStore()
        let key = MaerSyncCarrierTests.FakeTransport.key(MaerSyncSession.statsKind, "A")
        let carrier: any StatsCarrier
        switch way {
        case "service":
            _ = transport.foreignWrite(kind: MaerSyncSession.statsKind, scope: "A", body: Self.later)
            let (session, made) = service(transport, AppStorageKeys.store)
            made.start {}
            await session.refresh(by: "witness")
            carrier = made
        case "cloud":
            zone.foreignWrite(CloudStatsRecord(deviceId: "A", payload: Self.later, t: 1))
            carrier = CloudKitStatsCarrier(database: zone, fallback: KeyValueStatsCarrier(store: store), defaults: AppStorageKeys.store)
            await carrier.refresh(by: "witness")
        default:
            store.set(Self.later, forKey: ListeningStatsSync.key(forDeviceId: "A"))
            carrier = KeyValueStatsCarrier(store: store)
        }
        carrier.publishFormer(Self.former, deviceId: "A", by: "witness")
        // The own pot goes out after it: once it stands, the other one had its turn.
        carrier.publish(Self.own, deviceId: "B", by: "witness")
        await eventually("the own pot stands") {
            transport.documents[MaerSyncCarrierTests.FakeTransport.key(MaerSyncSession.statsKind, "B")] != nil
                || zone.records["B"] != nil || (way == "key value" && carrier.pots()["B"] != nil)
        }
        #expect(transport.documents[key]?.body ?? Self.later == Self.later)
        #expect(zone.records["A"]?.record.payload ?? Self.later == Self.later)
        #expect(way != "key value" || store.dictionaryRepresentation[ListeningStatsSync.key(forDeviceId: "A")] as? Data == Self.later)
    }

    /// Another phone wrote since this one last asked, and a write of this
    /// one is on its way: with nothing there at the last asking, and with a pot.
    @Test("CloudKit: what the old phone sent since the last asking stays", arguments: [false, true])
    func theCloudMovedOn(stoodBefore: Bool) async throws {
        let zone = CloudKitStatsCarrierTests.FakeZone()
        func record(_ seconds: Int) throws -> CloudStatsRecord {
            let pot = ListeningStatsData(secondsPerDay: ["d": seconds], secondsPerItem: ["rss:f:old": seconds])
            return CloudStatsRecord(deviceId: "A", payload: try MaerSyncStatsWire.encode(pot), t: Double(seconds))
        }
        if stoodBefore { zone.foreignWrite(try record(90)) }
        let carrier = CloudKitStatsCarrier(database: zone, fallback: KeyValueStatsCarrier(store: InMemoryCloudStore()),
                                           defaults: AppStorageKeys.store)
        await carrier.refresh(by: "witness")
        zone.foreignWrite(try record(130))
        carrier.publishFormer(Self.former, deviceId: "A", by: "witness")
        // A round sends what waits before it asks.
        await carrier.refresh(by: "witness")
        #expect(zone.records["A"]?.record == (try record(130)), "thirty seconds of the old phone are gone")
    }

    @Test("the key-value store writes whole and asks nothing, so nothing goes out there under another id")
    func theKeyValueStore() throws {
        let store = InMemoryCloudStore()
        KeyValueStatsCarrier(store: store).publishFormer(Self.former, deviceId: "A", by: "witness")
        #expect(store.dictionaryRepresentation[ListeningStatsSync.key(forDeviceId: "A")] == nil)
    }
}
#endif
