// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The carrier's ceiling decides what TRAVELS, never what stays. Before:
/// `save()` cut the local item pot to the cap as soon as the carrier said
/// it had a ceiling, and the cloud carrier says that whenever it falls
/// back mid-session (the account went away); a migrated pot above the cap
/// was cut for good on the next fallback, and no channel holds those
/// seconds but the file.
@MainActor
struct StatsLocalPotTests {
    private final class FlippingCarrier: StatsCarrier {
        let name = "flip-fake"
        var hasRoomLimit = false
        let hasDeliveredFirst = true
        var published: [ListeningStatsData] = []
        func publish(_ pot: ListeningStatsData, deviceId: String, by caller: String) { published.append(pot) }
        func pots() -> [String: ListeningStatsData] { [:] }
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        func refresh(by caller: String) async {}
    }

    @Test("the carrier's ceiling never caps the LOCAL pot: more entries than the cap, the carrier flips, after the write all are still there", .ownStores)
    func theCeilingNeverCutsTheLocalPot() async throws {
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        #expect(AppStorageKeys.syncAcrossDevicesEnabled, "without the switch nothing travels")
        let carrier = FlippingCarrier()
        let database = OwnDatabase.make()
        func store() -> ListeningStatsStore {
            ListeningStatsStore(carrier: carrier, database: database,
                                deviceIds: StatsDeviceIds(lasting: { "ceiling-device" }, leave: { false }))
        }
        let stats = store()
        // More entries than the cap, one second each, and one live station
        // more: under a cut the entries are the first to go.
        let ids = (0..<(ListeningStatsSync.itemPotCap + 100)).map { "cap:probe:\($0)" }
        for id in ids { stats.addSeconds(1, itemId: id) }
        stats.addSeconds(5, itemId: "radio:rb:cap")
        #expect(stats.ownData.secondsPerItem.count == ids.count + 1, "the precondition: every entry is in the pot")

        // The account goes away: the carrier now has a ceiling.
        carrier.hasRoomLimit = true
        stats.flush()
        #expect(stats.ownData.secondsPerItem.count == ids.count + 1,
                "the local pot keeps every entry; the ceiling shapes only what travels")
        // What travelled: the days and the station, none of the other titles.
        let travelled = try #require(carrier.published.last, "nothing travelled")
        #expect(travelled.secondsPerItem == ["radio:rb:cap": 5])
        #expect(travelled.secondsPerDay.values.reduce(0, +) == ids.count + 5)
        // And the rows hold what the memory holds: the next start reads all.
        await stats.awaitPendingWrites()
        #expect(store().ownData.secondsPerItem == stats.ownData.secondsPerItem, "the write cut the pot in the rows")
    }
}
#endif
