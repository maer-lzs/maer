// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Combine
@testable import Maer

/// A device name on its own is nothing to write. Each device stamps its own
/// name on every list it reconciles; comparing the name made two devices
/// rewrite the same content after each other on every round. The witnesses
/// run two devices on one carrier through the name seam and count the
/// writes once things have settled.
@MainActor
struct PlaylistDeviceNameTests {
    private final class RecordingCarrier: PlaylistCarrier {
        var name: String { "recording" }
        var snapshot = MaerPlaylistMerge.Snapshot()
        var stores = 0
        func held() -> MaerPlaylistMerge.Snapshot { snapshot }
        func store(_ snapshot: MaerPlaylistMerge.Snapshot) {
            self.snapshot = snapshot
            stores += 1
        }
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        func refresh(by caller: String) async {}
    }

    /// One device: its own store in its own directory, its own settings, its own name.
    private struct Device {
        let store: MaerPlaylists
        let runner: MaerPlaylistCloudSync
    }

    /// The two devices `Geraet-A` and `Geraet-B` on one carrier, gone after `body`.
    private func withTwoDevices(_ body: (RecordingCarrier, Device, Device) throws -> Void) throws {
        let folder = try OwnFolder()
        let settings = [OwnDefaults(), OwnDefaults()]
        defer {
            folder.remove()
            settings.forEach { $0.remove() }
        }
        let carrier = RecordingCarrier()
        func device(_ name: String, _ own: OwnDefaults) -> Device {
            let store = MaerPlaylists(database: folder.database("\(name).sqlite"), defaults: own.defaults)
            return Device(store: store, runner: MaerPlaylistCloudSync(
                carrier: carrier, playlists: store, itemIdMap: { $0 }, deviceName: { name },
                identity: { nil }, idFormSettled: { true }, syncEnabled: { true }))
        }
        try body(carrier, device("Geraet-A", settings[0]), device("Geraet-B", settings[1]))
    }

    @Test("the comparison does not see the device name, but sees every other difference")
    func theComparisonIgnoresOnlyTheDeviceName() {
        let base = MaerPlaylistMerge.Entry(name: "Morgens", updatedAt: 100, itemIds: ["rss:a"],
                                           device: "iPhone")
        var renamedDevice = base
        renamedDevice.device = "iPad"
        var unnamed = base
        unnamed.device = nil
        #expect(!MaerPlaylistMerge.differs(["l": base], ["l": renamedDevice]))
        #expect(!MaerPlaylistMerge.differs(["l": base], ["l": unnamed]))

        var moreItems = renamedDevice
        moreItems.itemIds.append("rss:b")
        var laterClock = base
        laterClock.updatedAt = 101
        var otherListName = base
        otherListName.name = "Abends"
        #expect(MaerPlaylistMerge.differs(["l": base], ["l": moreItems]))
        #expect(MaerPlaylistMerge.differs(["l": base], ["l": laterClock]))
        #expect(MaerPlaylistMerge.differs(["l": base], ["l": otherListName]))
        #expect(MaerPlaylistMerge.differs(["l": base], [:]))
    }

    @Test("two devices on one carrier: after settling, no write over five rounds, a real change writes once with its own name")
    func twoDevicesSettleAndStayQuiet() throws {
        try withTwoDevices { carrier, a, b in
            let list = a.store.create(name: "Morgens")
            _ = a.store.add(itemId: "rss:f:e1", to: list.id)
            for _ in 0..<3 {
                a.runner.reconcile()
                b.runner.reconcile()
            }
            #expect(carrier.stores >= 1, "the list reached the carrier at all")
            #expect(b.store.playlist(id: list.id)?.itemIds == ["rss:f:e1"], "the other device holds the list")

            let settled = carrier.stores
            for _ in 0..<5 {
                a.runner.reconcile()
                b.runner.reconcile()
            }
            #expect(carrier.stores == settled, "two device names alone are no reason to write")

            _ = b.store.add(itemId: "rss:f:e2", to: list.id)
            b.runner.reconcile()
            #expect(carrier.stores == settled + 1, "a real change is written once")
            let written = try #require(carrier.snapshot.lists[list.id])
            #expect(written.device == "Geraet-B", "the change carries the name of the device that made it")
            #expect(written.itemIds == ["rss:f:e1", "rss:f:e2"])

            let changed = carrier.stores
            for _ in 0..<5 {
                a.runner.reconcile()
                b.runner.reconcile()
            }
            #expect(carrier.stores == changed, "quiet again after the change")
            #expect(a.store.playlist(id: list.id)?.itemIds == ["rss:f:e1", "rss:f:e2"], "the change arrived")
            withExtendedLifetime((a.runner, b.runner)) {}
        }
    }

    @Test("a writer like 3.3 stamps its name in every round, the new runner then writes zero times")
    func anOldBuildStampingEveryRoundGetsNoAnswer() throws {
        try withTwoDevices { carrier, a, _ in
            let list = a.store.create(name: "Morgens")
            _ = a.store.add(itemId: "rss:f:e1", to: list.id)
            a.runner.reconcile()
            #expect(carrier.snapshot.lists[list.id]?.device == "Geraet-A", "the list stands at the carrier")

            // The old build writes the same content and clock under its own
            // name whenever it reconciles. Here it does so on every round, past
            // the runner's counter, which only counts the new runner's writes.
            let settled = carrier.stores
            for _ in 0..<5 {
                for (id, entry) in carrier.snapshot.lists {
                    var stamped = entry
                    stamped.device = "Altes-Geraet"
                    carrier.snapshot.lists[id] = stamped
                }
                a.runner.reconcile()
            }
            #expect(carrier.snapshot.lists[list.id]?.device == "Altes-Geraet", "the old build's name stood there each round")
            #expect(carrier.stores == settled, "the new runner never answers a name")
            withExtendedLifetime(a.runner) {}
        }
    }

    /// The local side of the same question: a merge that differs from this
    /// device's lists only in the device name applies nothing. Counted are
    /// the writes to each device's own store (every `apply` and `save` goes
    /// through its change signal) besides the carrier's. Today the local
    /// side wins a tie of clocks, so only the name of the device itself
    /// comes back; the witness must also hold if the tie went the other way.
    @Test("two devices settled: over five rounds no write to the carrier and none in either of the stores")
    func settledDevicesWriteNothingLocally() throws {
        try withTwoDevices { carrier, a, b in
            let list = a.store.create(name: "Morgens")
            _ = a.store.add(itemId: "rss:f:e1", to: list.id)
            for _ in 0..<3 {
                a.runner.reconcile()
                b.runner.reconcile()
            }
            #expect(b.store.playlist(id: list.id)?.itemIds == ["rss:f:e1"], "the precondition: both devices hold the list")

            final class Counter { var writes = 0 }
            let local = Counter()
            let watching = [a.store.objectWillChange.sink { local.writes += 1 },
                            b.store.objectWillChange.sink { local.writes += 1 }]
            let settled = carrier.stores
            for _ in 0..<5 {
                a.runner.reconcile()
                b.runner.reconcile()
            }
            #expect(carrier.stores == settled, "no carrier write")
            #expect(local.writes == 0, "no write to either store: \(local.writes)")

            // The counter sees a real local write, so a zero above is a measurement.
            _ = b.store.add(itemId: "rss:f:e2", to: list.id)
            #expect(local.writes > 0, "the precondition: the change signal counts a store write")
            withExtendedLifetime((a.runner, b.runner, watching)) {}
        }
    }
}
#endif
