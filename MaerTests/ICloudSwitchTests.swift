// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import SwiftUI
import UIKit
@testable import Maer

/// The visible iCloud switch: with Mär Sync set up it is visibly off
/// and locked, with a sentence and a way to the Mär Sync page; without Mär Sync it is
/// the one switch. Never do both carry.
@MainActor
struct ICloudSwitchTests {
    @Test("The states: free without the service, locked with the service")
    func theStates() {
        #expect(ICloudSwitch.state(serviceConfigured: false) == .free)
        #expect(ICloudSwitch.state(serviceConfigured: true) == .lockedServiceCarries)
    }

    @Test("Mär Sync set up: no carrier writes to iCloud, and the switch stands off and locked")
    func theServiceCarriesEverything() throws {
        let access = MaerSyncAccess(baseURL: try #require(URL(string: "https://sync.example.test")), token: "a-token")
        #expect(StandCarriers.make(access: access) is MaerSyncStandCarrier)
        #expect(ClaimCarriers.make(access: access) is MaerSyncClaimCarrier)
        #expect(StatsCarriers.make(access: access) is MaerSyncStatsCarrier)
        #expect(ChoiceCarriers.make(access: access) is MaerSyncChoiceCarrier)
        #expect(PlaylistCarriers.make(access: access) is MaerSyncPlaylistCarrier)
        #expect(ICloudSwitch.state(serviceConfigured: true) == .lockedServiceCarries)
    }

    /// A switch as a person finds it in the list.
    private struct Shown: Equatable {
        let isOn: Bool
        let answers: Bool
    }

    private func views<Kind: UIView>(_ kind: Kind.Type, in view: UIView) -> [Kind] {
        view.subviews.flatMap { ($0 as? Kind).map { [$0] } ?? views(kind, in: $0) }
    }

    /// The rows of the settings in a list of their own, the switch on: every
    /// switch from top to bottom, and the number of rows.
    private func drawn(serviceConfigured: Bool, switches: Int) async -> (switches: [Shown], rows: Int) {
        let list = NavigationStack {
            List {
                ICloudSwitchRows(iCloud: ICloudSwitch.state(serviceConfigured: serviceConfigured), isOn: .constant(true))
            }
        }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = UIHostingController(rootView: list)
        window.isHidden = false
        defer { window.isHidden = true }
        await eventually("the list drew \(switches) switches") {
            window.layoutIfNeeded()
            return views(UISwitch.self, in: window).count >= switches
        }
        let found = views(UISwitch.self, in: window)
            .sorted { $0.convert($0.bounds, to: window).minY < $1.convert($1.bounds, to: window).minY }
        let rows = views(UICollectionView.self, in: window).reduce(0) { sum, list in
            sum + (0..<list.numberOfSections).reduce(0) { $0 + list.numberOfItems(inSection: $1) }
        }
        return (found.map { Shown(isOn: $0.isOn, answers: $0.isEnabled) }, rows)
    }

    @Test("the settings: without the service one switch that answers; with it iCloud stands below, off and locked, with a row for the reason")
    func theWiring() async {
        let free = await drawn(serviceConfigured: false, switches: 1)
        #expect(free.switches == [Shown(isOn: true, answers: true)])
        #expect(free.rows == 1)
        let locked = await drawn(serviceConfigured: true, switches: 2)
        #expect(locked.switches == [Shown(isOn: true, answers: true), Shown(isOn: false, answers: false)])
        #expect(locked.rows == 3, "the switch, the locked iCloud and the reason")
    }

    @Test("a locked switch is drawn weaker than one that answers")
    func aLockedSwitchShowsTheLock() {
        #expect(AppSwitch<Text>.opacity(isEnabled: true) == 1)
        #expect(AppSwitch<Text>.opacity(isEnabled: false) == 0.6)
    }
}
#endif
