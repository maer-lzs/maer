// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A stand in the Mär sync pot can carry a fifth number that this version
/// does not know. It reads the stand like any other, and what it writes
/// itself leaves the number of every other title in the pot.
@MainActor
struct FifthStandNumberTests {
    private static let episode = "abspod:show:episode"
    private static let five: [Double] = [2_400, 5_000, 3_600, 0, 7_943_692_880_378_838]

    private static let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "witness")

    private func session(_ transport: MaerSyncCarrierTests.FakeTransport, defaults: UserDefaults) -> MaerSyncSession {
        MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(), access: { Self.access },
                        deviceId: { "dev-a" }, defaults: defaults)
    }

    @Test("Both spellings of the number are read to the unit",
          arguments: ["9007199254740991", "9.007199254740991E15", "9.007199254740991e+15"])
    func spellings(_ number: String) throws {
        let body = Data(#"{"\#(Self.episode)":[2400,5000,3600,0,\#(number)]}"#.utf8)
        #expect(try MaerSyncStandsWire.decode(body) == [Self.episode: [2_400, 5_000, 3_600, 0, 9_007_199_254_740_991]])
    }

    @Test("The pot is written with the number as it was read")
    func written() throws {
        let again = try MaerSyncStandsWire.decode(MaerSyncStandsWire.encode([Self.episode: Self.five]))
        #expect(again == [Self.episode: Self.five])
    }

    @Test("A stand with the number is taken like one without")
    func taken() async throws {
        let merged = PodcastCloudSync.merge(local: [Self.episode: [1_200, 1_000, 3_600]], cloud: [Self.episode: Self.five])
        let here = try #require(merged.toLocal[Self.episode])
        #expect(here[0] == 2_400 && here[1] == 5_000 && ProgressMark.markedDuration(here) == 3_600)
        #expect(ProgressMark.markedForm(Self.five) == nil, "a zero in slot 3 is no form")
        #expect(merged.toCloud.isEmpty)
        let store = try await StandStore(connection: try SQLiteConnection(path: ":memory:"))
        try await store.upsert(try #require(Stand(itemId: Self.episode, entry: Self.five)))
        #expect(try await store.stand(for: Self.episode)?.entry.prefix(3) == [2_400, 5_000, 3_600])
    }

    @Test("A write of another title leaves the number in the pot")
    func anotherTitle() async throws {
        let name = "fifth-number-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = MaerSyncCarrierTests.FakeTransport()
        transport.foreignWrite(kind: MaerSyncSession.standsKind, scope: "",
                               body: try MaerSyncStandsWire.encode([Self.episode: Self.five]))
        let carrier = MaerSyncStandCarrier(session: session(transport, defaults: defaults))
        await carrier.refresh(by: "witness")
        #expect(carrier.stands()[Self.episode] == Self.five)
        carrier.write(upserts: ["rss:a:1": [100, 6_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        #expect(try transport.stands() == [Self.episode: Self.five, "rss:a:1": [100, 6_000]])
    }
}
#endif
