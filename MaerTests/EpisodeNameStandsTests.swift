// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The stands of a pot that holds outward names: read under the ids of this
/// device, written on under the name where it stands, an unknown one left
/// where it is. The runner itself runs, over a carrier that only records.
@MainActor
@Suite(.ownStores)
struct EpisodeNameStandsTests {
    init() { AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync) }

    typealias Carrier = StandCarrierTests.RecordingCarrier

    static let id = "rss:894b98198033842e:https://audio.probe.example/folge1.mp3?token=erfunden123"
    static let name = "rss:894b98198033842e:s:3ec4ebd47f33b4803d6a94eff79e2d3f"
    /// The moments lie in the past, far from every other witness.
    static let early = 1_790_000_000_000.0, late = 1_790_000_001_000.0

    /// A runner over its own stock, its pot and the episodes it knows.
    private static func runner(local: [String: [Double]] = [:], pot: [String: [Double]], known: [String])
        throws -> (sync: PodcastCloudSync, carrier: Carrier, defaults: UserDefaults) {
        let defaults = try #require(UserDefaults(suiteName: "episode-names-\(UUID().uuidString)"))
        for (id, entry) in local { ListeningStore.store(id, entry: entry, in: defaults) }
        let carrier = Carrier()
        carrier.held = pot
        let sync = PodcastCloudSync(carrier: carrier, defaults: defaults)
        sync.episodes = KnownEpisodes { known }
        return (sync, carrier, defaults)
    }

    private static func stands(_ value: JSONValue?) throws -> [String: [Double]] {
        try #require(value?.object).mapValues { try #require($0.ints).map(Double.init) }
    }

    /// The stage that reads: the cases of the one that writes are not this build's.
    nonisolated static let reading = EpisodeNamesTests.asked("stands").filter { $0["input"]?["stage"]?.string == "L" }

    @Test("shared cases: ten rounds of the stage that reads")
    func casesLoaded() { #expect(Self.reading.count == 10) }

    @Test("shared cases: a round over a pot with outward names", arguments: reading)
    func round(_ c: SharedCase) throws {
        let input = try c.value("input"), expect = try c.value("expect")
        let served = try Self.stands(input["served"])
        let (sync, carrier, defaults) = try Self.runner(local: Self.stands(input["local"]), pot: served,
                                                        known: input["known"]?.strings ?? [])
        sync.reconcile(caller: "witness")
        #expect(try ListeningStore.positions(in: defaults) == Self.stands(expect["local"]), "\(c.slug): the stock")
        #expect(try carrier.held == Self.stands(expect["document"]), "\(c.slug): the pot")
        #expect(!carrier.writes.isEmpty == expect["writes"]?.bool, "\(c.slug): writes")
        // Settled: the next round has nothing to say.
        let after = carrier.writes.count
        sync.reconcile(caller: "witness")
        #expect(carrier.writes.count == after, "\(c.slug): a second round writes again")
    }

    @Test("a name nobody knows yet stays in the pot; once the episode is known one round reads it and writes nothing")
    func theEpisodeBecomesKnown() async throws {
        let (sync, carrier, defaults) = try Self.runner(pot: [Self.name: [900, Self.late]], known: [])
        var known: [String] = []
        let episodes = KnownEpisodes { known }
        sync.episodes = episodes
        sync.reconcile(caller: "witness")
        #expect(ListeningStore.positions(in: defaults).isEmpty, "an unknown name came into the stock")
        // may be nil: then nothing waits, and the stock below says so.
        await episodes.changed()?.value
        #expect(ListeningStore.positions(in: defaults).isEmpty, "read although the episode is still unknown")
        known = [Self.id]
        // may be nil: then nothing waits, and the stock below says so.
        await episodes.changed()?.value
        #expect(ListeningStore.backup(Self.id, in: defaults) == [900, Self.late])
        #expect(carrier.writes.isEmpty)
        #expect(episodes.changed() == nil, "a family that found its names still waits")
    }

    @Test("the play start of an episode this device has no stand for takes the stand under its name, and writes no zero")
    func thePlayStartFindsTheName() throws {
        let (sync, carrier, defaults) = try Self.runner(pot: [Self.name: [900, Self.late]], known: [])
        sync.reconcile(changedId: Self.id, pushing: false)
        #expect(ListeningStore.backup(Self.id, in: defaults) == [900, Self.late])
        #expect(carrier.writes.isEmpty)
    }

    @Test("a single stand goes out under the name the pot holds, the id is not laid open")
    func aSingleStandKeepsTheName() throws {
        let (sync, carrier, _) = try Self.runner(local: [Self.id: [950, Self.late]], pot: [Self.name: [900, Self.early]], known: [])
        sync.reconcile(changedId: Self.id)
        #expect(carrier.held == [Self.name: [950, Self.late]])
        // Marked unplayed: the zero goes under the name as well.
        let (second, zero, _) = try Self.runner(pot: [Self.name: [900, Self.early]], known: [])
        second.reconcile(changedId: Self.id)
        #expect(zero.held[Self.id] == nil && zero.held[Self.name]?.first == 0)
    }

    @Test("a finished episode of a show nobody follows leaves a pot with a ceiling under both of its names")
    func theCleanupTakesBothNames() {
        let names = EpisodeNames(document: [Self.id, Self.name], known: { [Self.id] })
        #expect(names.entries(of: [Self.id], in: [Self.id, Self.name, "rss:a:b"]) == [Self.id, Self.name])
    }

    /// Who heard a stand (`StandPerson`) goes wherever the stand goes, and
    /// never over to the stand of somebody else.
    @Test("a stand keeps its fifth number under either name: read, taken in, moved in the stock, and on its way out")
    func theFifthNumberStays() throws {
        let heard = 7_943_692_880_378_838.0
        let named = [900, Self.late, 3_600, 0, heard], plain = [950, Self.late + 1_000, 3_600]
        let names = EpisodeNames(document: [Self.id, Self.name], known: { [Self.id] })
        #expect(names.stands([Self.name: named, Self.id: [100, Self.early]]) == [Self.id: named], "the outward name wins")
        #expect(names.stands([Self.id: named, Self.name: [100, Self.early]]) == [Self.id: named], "the id wins")
        #expect(names.stands([Self.name: named, Self.id: plain]) == [Self.id: plain], "the number went over to another stand")
        #expect(EpisodeNames.settled([Self.id: named], in: [Self.name: [100, Self.early]]) == [Self.name: named])
        #expect(EpisodeNames.settled([Self.id: plain], in: [Self.name: named]) == [Self.name: plain])

        let (sync, _, defaults) = try Self.runner(pot: [Self.name: named], known: [Self.id])
        sync.reconcile(caller: "witness")
        #expect(ListeningStore.backup(Self.id, in: defaults) == named)
        let (second, carrier, stock) = try Self.runner(local: [Self.name: named], pot: [Self.name: [100, Self.early]], known: [Self.id])
        second.reconcile(caller: "witness")
        #expect(ListeningStore.positions(in: stock) == [Self.id: named], "moved from the name to the id")
        #expect(carrier.held == [Self.name: named])
    }
}
#endif
