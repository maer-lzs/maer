// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The two documents every device has for itself, the claim and the
/// statistics, read with outward names in them. The names are translated
/// before anything is compared, or this device would take its own pot for
/// another device's and count twice.
@MainActor
@Suite(.ownStores)
struct EpisodeNamePotsTests {
    init() { AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync) }

    // MARK: - The claim

    private static func claim(_ value: JSONValue?) throws -> PlaybackClaim {
        let fields = try #require(value)
        return PlaybackClaim(deviceId: try #require(fields["device"]?.string), itemId: try #require(fields["item"]?.string),
                             t: Double(try #require(fields["t"]?.int)), position: Double(try #require(fields["pos"]?.int)))
    }

    private static func claims(over carrier: ClaimCarrierTests.RecordingCarrier, known: [String], at now: Double) -> PlaybackClaimSync {
        let sync = PlaybackClaimSync(carrier: carrier, deviceId: { "dev-a" }, deviceName: { "iPhone" }, now: { now })
        sync.episodes = KnownEpisodes { known }
        return sync
    }

    @Test("shared cases: another device's claim names the episode of this one", arguments: EpisodeNamesTests.asked("claimRead"))
    func claimRead(_ c: SharedCase) throws {
        let input = try c.value("input")
        let served = try Self.claim(input["claim"])
        let carrier = ClaimCarrierTests.RecordingCarrier()
        carrier.held = [served]
        let sync = Self.claims(over: carrier, known: input["known"]?.strings ?? [], at: served.t + 1_000)
        let read = try #require(sync.allClaims().first)
        // An episode nobody knows here keeps the name: the surfaces find no
        // title for it, as for every id of another device.
        #expect(read.itemId == c["expect"]?["item"]?.string ?? served.itemId, "\(c.slug)")
        #expect(read.position == served.position && read.t == served.t)
        #expect(carrier.written.isEmpty)
    }

    @Test("a takeover is found although the other device names the episode outward")
    func theTakeoverIsFound() throws {
        let served = try Self.claim(try #require(EpisodeNamesTests.asked("claimRead").first)["input"]?["claim"])
        let carrier = ClaimCarrierTests.RecordingCarrier()
        carrier.held = [served]
        let sync = Self.claims(over: carrier, known: [EpisodeNameStandsTests.id], at: served.t + 1_000)
        var seen: [String] = []
        sync.onForeignClaim = { seen.append($0.itemId) }
        sync.poll()
        #expect(seen == [EpisodeNameStandsTests.id])
    }

    @Test("shared cases: this build writes its claim under the id", arguments: EpisodeNamesTests.asked("claimWrite").filter { $0["input"]?["stage"]?.string == "L" })
    func claimWrite(_ c: SharedCase) throws {
        let own = try Self.claim(try c.value("input")["claim"])
        let carrier = ClaimCarrierTests.RecordingCarrier()
        let sync = Self.claims(over: carrier, known: [own.itemId], at: own.t)
        sync.claim(itemId: own.itemId, position: own.position)
        #expect(carrier.written.map(\.itemId) == [c["expect"]?["item"]?.string], "\(c.slug)")
    }

    // MARK: - The statistics

    /// A pot's titles hold no more than its days (`ListeningStatsSync.plausible`).
    private static var day: [String: Int] { ["2026-01-02": 3_600] }

    private static func pot(_ value: JSONValue?) throws -> ListeningStatsData {
        ListeningStatsData(secondsPerDay: day, secondsPerItem: try #require(value?.object).mapValues { try #require($0.int) })
    }

    private static func names(in pots: [ListeningStatsData], known: JSONValue?) -> EpisodeNames {
        EpisodeNames(document: pots.flatMap { Array($0.secondsPerItem.keys) }, known: { known?.strings ?? [] })
    }

    @Test("shared cases: the seconds of an episode over every device's pot", arguments: EpisodeNamesTests.asked("statsRead"))
    func statsRead(_ c: SharedCase) throws {
        let input = try c.value("input")
        let foreign = try #require(input["foreign"]?.array).map { try Self.pot($0) }
        let names = Self.names(in: foreign, known: input["known"])
        let pots = Dictionary(uniqueKeysWithValues: foreign.enumerated().map { ("dev-\($0.offset)", names.seconds($0.element)) })
        let sum = ListeningStatsSync.merged(local: try Self.pot(input["own"]), ownDeviceId: "dev-own", foreign: pots)
        #expect(try sum.secondsPerItem == Self.pot(c["expect"]).secondsPerItem, "\(c.slug)")
    }

    @Test("shared cases: the own pot under other names is no other device's", arguments: EpisodeNamesTests.asked("statsAnotherDevice"))
    func statsAnotherDevice(_ c: SharedCase) throws {
        let input = try c.value("input")
        let observed = try Self.pot(input["observed"]), previous = try Self.pot(input["previous"])
        let names = Self.names(in: [observed, previous], known: input["known"])
        let another = ListeningStatsSync.anotherDeviceWrites(observed: names.seconds(observed), previous: names.seconds(previous),
                                                             own: try Self.pot(input["own"]))
        #expect(another == c["expect"]?.bool, "\(c.slug)")
    }

    @Test("shared cases: the own pot taken back counts an episode once", arguments: EpisodeNamesTests.asked("statsTakeBack"))
    func statsTakeBack(_ c: SharedCase) throws {
        let input = try c.value("input")
        let served = try Self.pot(input["pot"]), own = try Self.pot(input["own"])
        let names = Self.names(in: [served], known: input["known"])
        let taken = ListeningStatsSync.adoptedOwnPot(takesBack: true, own: own, pot: names.seconds(served)) ?? own
        #expect(try taken == Self.pot(c["expect"]), "\(c.slug)")
    }

    @Test("a sum over a pot that came from elsewhere stops at the largest number")
    func theSumStops() {
        let pot = ListeningStatsData(secondsPerItem: [EpisodeNameStandsTests.id: Int.max, EpisodeNameStandsTests.name: 5])
        let names = EpisodeNames(document: pot.secondsPerItem.keys, known: { [EpisodeNameStandsTests.id] })
        #expect(names.seconds(pot).secondsPerItem == [EpisodeNameStandsTests.id: Int.max])
    }

    /// A carrier that holds what the witness lays there.
    private final class HoldingCarrier: StatsCarrier {
        let name = "holding-fake"
        let hasRoomLimit = false
        let hasDeliveredFirst = true
        var held: [String: ListeningStatsData] = [:]
        var published: [ListeningStatsData] = []
        func publish(_ pot: ListeningStatsData, deviceId: String, by caller: String) { published.append(pot) }
        func pots() -> [String: ListeningStatsData] { held }
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        func refresh(by caller: String) async {}
    }

    @Test("the store shows one line for an episode two devices name differently, and publishes its own id")
    func theStoreReadsTheNames() async throws {
        let directory = try NavidromeRekeyTests.temporaryDirectory("episode-names-stats")
        defer { try? FileManager.default.removeItem(at: directory) }
        let carrier = HoldingCarrier()
        carrier.held["dev-other"] = ListeningStatsData(secondsPerDay: Self.day, secondsPerItem: [EpisodeNameStandsTests.name: 30])
        let store = ListeningStatsStore(carrier: carrier,
                                        database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path),
                                        history: ListeningStatsSyncTests.RecordingHistory(),
                                        deviceIds: StatsDeviceIds(lasting: { "dev-own" }, leave: { false }))
        var known: [String] = []
        let episodes = KnownEpisodes { known }
        store.episodes = episodes
        store.start()
        #expect(store.seconds(forItemId: EpisodeNameStandsTests.name) == 30, "an unknown name keeps its line")
        known = [EpisodeNameStandsTests.id]
        // may be nil: then nothing waits, and the seconds below say so.
        await episodes.changed()?.value
        #expect(store.seconds(forItemId: EpisodeNameStandsTests.id) == 30, "the episode became known and was not read again")
        store.addSeconds(60, itemId: EpisodeNameStandsTests.id)
        #expect(store.seconds(forItemId: EpisodeNameStandsTests.id) == 90)
        #expect(store.seconds(forItemId: EpisodeNameStandsTests.name) == 0)
        #expect(carrier.published.allSatisfy { $0.secondsPerItem[EpisodeNameStandsTests.name] == nil })
        await store.awaitPendingWrites()
    }

    /// Rows that hold `seconds` under each id, written by a start before.
    private static func rows(_ seconds: [String: Int], in database: MaerDatabase) async -> ListeningStatsData {
        let earlier = store(HoldingCarrier(), database)
        for (id, count) in seconds { earlier.addSeconds(count, itemId: id) }
        await earlier.awaitPendingWrites()
        return earlier.ownData
    }

    private static func store(_ carrier: HoldingCarrier, _ database: MaerDatabase) -> ListeningStatsStore {
        ListeningStatsStore(carrier: carrier, database: database, history: ListeningStatsSyncTests.RecordingHistory(),
                            shelf: database.restingShelf, deviceIds: StatsDeviceIds(lasting: { "dev-own" }, leave: { false }))
    }

    @Test("rows that hold an episode under its outward name take the owed own pot back without counting it twice, now and at the next start")
    func theOwedPotCountsOnce() async throws {
        let directory = try NavidromeRekeyTests.temporaryDirectory("episode-names-owed")
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path)
        let id = EpisodeNameStandsTests.id, name = EpisodeNameStandsTests.name
        let before = await Self.rows([name: 100], in: database)
        try #require(before.secondsPerItem == [name: 100], "the precondition: the rows hold the name")
        let shelf = try #require(database.restingShelf)
        try shelf.lay(ListeningStatsStore.RowsMark(), of: "statsRows", owner: "device")
        try shelf.lay(ListeningStatsStore.OwedPot(owed: true), of: "statsOwed", owner: "device")
        for start in ["owed", "next"] {
            let carrier = HoldingCarrier()
            carrier.held["dev-own"] = before
            let stats = Self.store(carrier, database)
            stats.episodes = KnownEpisodes { [id] }
            stats.start()
            await stats.awaitPendingWrites()
            #expect(stats.seconds(forItemId: id) == 100, "\(start)")
            #expect(carrier.published.last?.secondsPerItem == [id: 100], "\(start): \(carrier.published)")
        }
    }

    @Test("the pot kept beside another account's totals goes out under the id once the episode is known")
    func thePotBesideTakesTheId() async throws {
        let directory = try NavidromeRekeyTests.temporaryDirectory("episode-names-beside")
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path)
        let id = EpisodeNameStandsTests.id, name = EpisodeNameStandsTests.name
        // The rows name another title: an id they held would count as known.
        let other = "rss:a:b"
        _ = await Self.rows([other: 130], in: database)
        let shelf = try #require(database.restingShelf)
        try shelf.lay(ListeningStatsStore.Ledger(since: ListeningStatsData(secondsPerItem: [other: 100])), of: "statsLedger", owner: "device")
        let carrier = HoldingCarrier()
        carrier.held["dev-own"] = ListeningStatsData(secondsPerDay: Self.day, secondsPerItem: [name: 900])
        let stats = Self.store(carrier, database)
        var known: [String] = []
        let episodes = KnownEpisodes { known }
        stats.episodes = episodes
        stats.start()
        try #require(carrier.published.last?.secondsPerItem == [other: 30, name: 900], "the precondition: the pot goes out beside")
        stats.addSeconds(30, itemId: id)
        known = [id]
        // may be nil: then nothing waits, and the pot below says so.
        await episodes.changed()?.value
        stats.flush()
        #expect(carrier.published.last?.secondsPerItem == [other: 30, id: 900], "\(String(describing: carrier.published.last))")
        await stats.awaitPendingWrites()
    }
}
#endif
