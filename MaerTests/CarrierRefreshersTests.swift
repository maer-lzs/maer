// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The register of the running CloudKit carriers: a push that names a zone
/// wakes that zone's carrier alone, a push without a zone (or with one
/// nobody registered) wakes every carrier, a carrier that is gone is a
/// skipped entry. And the fence: every CloudKit carrier signs in, and the
/// two occasions that are not the start (push, scene active) ask the
/// register instead of naming the pot.
@MainActor
struct CarrierRefreshersTests {
    private final class Probe {
        var calls: [String] = []
    }

    /// A switch a gate reads at each asking.
    private final class Switch {
        var isOn = false
    }

    @Test("a zone wakes only its carrier; without a zone or with a foreign zone all fetch")
    func aZoneWakesItsCarrierAloneAndNoZoneWakesAll() async throws {
        let stats = Probe(), lists = Probe(), choices = Probe()
        // The register is one per process: what a case proves it proves on
        // its own probes, never on the number of all entries.
        defer { for probe in [stats, lists, choices] { CarrierRefreshers.unregister(probe) } }
        CarrierRefreshers.register(stats, zone: "probe-stats", gate: { true }) { stats.calls.append($0) }
        CarrierRefreshers.register(lists, zone: "probe-playlists", gate: { true }) { lists.calls.append($0) }
        CarrierRefreshers.register(choices, zone: "probe-choices", gate: { true }) { choices.calls.append($0) }
        let one = await CarrierRefreshers.refresh(zone: "probe-playlists", by: "push")
        #expect(one == 1, "a named zone asks exactly its carrier")
        #expect(lists.calls == ["push"])
        #expect(stats.calls.isEmpty && choices.calls.isEmpty, "the other zones stay quiet")

        await CarrierRefreshers.refreshAll(by: "scene active")
        #expect(stats.calls == ["scene active"])
        #expect(lists.calls == ["push", "scene active"])
        #expect(choices.calls == ["scene active"])

        let alien = await CarrierRefreshers.refresh(zone: "probe-nobody", by: "alien")
        #expect(alien >= 3, "a zone nobody registered wakes all")
        #expect([stats, lists, choices].allSatisfy { $0.calls.last == "alien" })
        // The probes stay alive until here on purpose: the entries are weak.
        withExtendedLifetime((stats, lists, choices)) {}
    }

    @Test("a vanished carrier drops out of the register; one behind a switch is asked only while the switch is on")
    func aGoneCarrierIsSkippedAndAClosedSwitchAsksNobody() async {
        do {
            let gone = Probe()
            // Weak like the carriers' own closures: a strong capture here
            // would keep the probe alive and prove nothing about the register.
            CarrierRefreshers.register(gone, zone: "probe-gone", gate: { true }) { [weak gone] in gone?.calls.append($0) }
            #expect(CarrierRefreshers.zones.contains("probe-gone"))
        }
        #expect(!CarrierRefreshers.zones.contains("probe-gone"), "a released carrier leaves the register")

        // The gate is asked at every refresh, not once at the sign-in.
        let stays = Probe()
        defer { CarrierRefreshers.unregister(stays) }
        let switched = Switch()
        CarrierRefreshers.register(stays, zone: "probe-stays", gate: { switched.isOn }) { stays.calls.append($0) }
        #expect(await CarrierRefreshers.refresh(zone: "probe-stays", by: "push") == 0, "with the switch off somebody was asked")
        await CarrierRefreshers.refreshAll(by: "push")
        #expect(stays.calls.isEmpty, "the switched-off switch did not hold its carrier back")
        switched.isOn = true
        #expect(await CarrierRefreshers.refresh(zone: "probe-stays", by: "push") == 1)
        #expect(stays.calls == ["push"])
        withExtendedLifetime(stays) {}
    }

    @Test("a signed-in zone with a closed gate wakes no other carrier")
    func aRegisteredZoneWithAClosedGateWakesNobodyElse() async throws {
        let closed = Probe(), open = Probe()
        defer { for probe in [closed, open] { CarrierRefreshers.unregister(probe) } }
        CarrierRefreshers.register(closed, zone: "probe-closed", gate: { false }) { closed.calls.append($0) }
        CarrierRefreshers.register(open, zone: "probe-open", gate: { true }) { open.calls.append($0) }
        // The zone is registered, its gate is closed: the push for it is
        // answered by nobody, not by everybody else.
        let asked = await CarrierRefreshers.refresh(zone: "probe-closed", by: "push")
        #expect(asked == 0, "a silenced zone is not a zone nobody registered")
        #expect(closed.calls.isEmpty && open.calls.isEmpty, "the other carrier stays quiet")
        // The two fallbacks stay: a zone nobody registered, and no zone.
        await CarrierRefreshers.refresh(zone: "probe-nobody", by: "push")
        await CarrierRefreshers.refreshAll(by: "scene active")
        #expect(open.calls == ["push", "scene active"] && closed.calls.isEmpty)
        withExtendedLifetime((closed, open)) {}
    }

    /// Every entry brings its own gate, because the switches differ. The
    /// register asked the iCloud switch for everyone while it served CloudKit
    /// alone; the service carrier behind that gate would fall silent exactly
    /// when it is the only transport left.
    @Test("a carrier with a closed gate is not asked, the others are")
    func aClosedGateSilencesOnlyItsOwnCarrier() async {
        let open = Probe(), closed = Probe()
        defer { for probe in [open, closed] { CarrierRefreshers.unregister(probe) } }
        CarrierRefreshers.register(open, zone: "probe-open", gate: { true }) { open.calls.append($0) }
        CarrierRefreshers.register(closed, zone: "probe-closed", gate: { false }) { closed.calls.append($0) }
        let asked = await CarrierRefreshers.refreshAll(by: "scene active")
        #expect(open.calls == ["scene active"])
        #expect(closed.calls.isEmpty, "a closed gate did not hold its own carrier back")
        #expect(asked >= 1)
        withExtendedLifetime((open, closed)) {}
    }

    /// The iCloud switch is one of those gates, no longer the register's own
    /// question: the four CloudKit carriers stay quiet with the switch off,
    /// and the service's session beside them does not care about it at all.
    @Test("the iCloud switch silences the CloudKit carriers, not the service", .ownStores)
    func theICloudSwitchSilencesTheCloudKitHalfOnly() async {
        let own = OwnDefaults()
        defer { own.remove() }
        let cloud = InMemoryCloudStore()
        let stands = CloudKitStandCarrier(database: CloudKitStandCarrierTests.FakeDatabase(),
                                          fallback: KeyValueStandCarrier(cloud: cloud, spacingSeconds: 0), defaults: own.defaults)
        let stats = CloudKitStatsCarrier(database: CloudKitStatsCarrierTests.FakeZone(),
                                         fallback: KeyValueStatsCarrier(store: cloud), defaults: own.defaults)
        let lists = CloudKitPlaylistCarrier(database: CloudKitPlaylistCarrierTests.FakeZone(),
                                            fallback: KeyValuePlaylistCarrier(store: cloud), defaults: own.defaults)
        let choices = CloudKitChoiceCarrier(database: CloudKitChoiceCarrierTests.FakeZone(),
                                            fallback: KeyValueChoiceCarrier(store: cloud), defaults: own.defaults)
        stands.start {}
        stats.start {}
        lists.start {}
        choices.start {}
        defer {
            stands.stop()
            stats.stop()
            lists.stop()
            choices.stop()
        }
        let transport = MaerSyncCarrierTests.FakeTransport()
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { MaerSyncIdentityTests.accessA }, deviceId: { "dev-a" }, defaults: own.defaults)
        session.start()
        defer { CarrierRefreshers.unregister(session) }
        await eventually("the session's first round ends") { session.refreshSettled }

        let zones = [CloudStandCodec.zoneName, CloudStatsCodec.zoneName, CloudPlaylistCodec.zoneName, CloudChoiceCodec.zoneName]
        for zone in zones {
            #expect(await CarrierRefreshers.refresh(zone: zone, by: "push") >= 1, "\(zone) did not sign in to the register")
        }
        let before = transport.requests
        AppStorageKeys.set(false, for: AppStorageKeys.podcastICloudSync)
        for zone in zones {
            #expect(await CarrierRefreshers.refresh(zone: zone, by: "push") == 0, "\(zone) fetches with iCloud switched off")
        }
        await CarrierRefreshers.refresh(zone: MaerSyncSession.serviceZone, by: "scene active")
        #expect(transport.requests > before, "the service hangs on the iCloud switch")
    }
}
#endif
