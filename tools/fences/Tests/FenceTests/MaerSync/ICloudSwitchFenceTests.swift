// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The rows of the travelling switch: which way carries is decided in
    /// `ICloudSwitch`, and the lock is drawn by the switch itself.
    @Suite struct ICloudSwitchFenceTests {
        static let settings = "Sources/Views/SettingsView.swift"
        static let component = "Sources/Views/AppSwitch.swift"
        static let rows = "ICloudSwitchRows(iCloud: ICloudSwitch.state(serviceConfigured: maerSyncConfigured), isOn: $podcastICloudSync)"
        static let reason = "NavigationLink { MaerSyncSettingsView() } label: { Text(\"iCloud is off because Mär Sync carries your data. To switch to iCloud, sign out of Mär Sync.\")"
        static let lock = ".opacity(Self.opacity(isEnabled: isEnabled))"

        @Test("the settings ask the one rule for the rows, the reason leads to the page of the service, and the switch draws its lock")
        func theRowsAskTheRule() throws {
            let files = try Tree.shared.sources()
            let settings = try files.at(Self.settings)
            let component = try files.at(Self.component)
            try Fence.wholeSet(files, offenders: [
                settings.replacing("ICloudSwitch.state(serviceConfigured: maerSyncConfigured)", with: ".free"),
                settings.replacing("iCloud is off because", with: "iCloud rests because"),
                component.replacing(Self.lock, with: ".opacity(1)"),
                TreeFile(path: "Sources/Views/X.swift", text: "let iCloud = ICloudSwitch.state(serviceConfigured: true)"),
            ]) { files in
                let settings = try files.at(Self.settings).squeezed
                let askers = files.filter { $0.code.contains("ICloudSwitch.state(") }.map(\.name)
                return (settings.contains(Self.rows) ? [] : ["the settings do not ask the rule for the rows"])
                    + (settings.contains(Self.reason) ? [] : ["the reason does not lead to the page of the service"])
                    + (try files.at(Self.component).squeezed.contains(Self.lock) ? [] : ["the switch does not draw its lock"])
                    + (askers == ["SettingsView.swift"] ? [] : ["the state of iCloud is asked in \(askers)"])
            }
        }

        static let bothWays = "} else { PlaybackClaimSync.shared.withdrawAtSwitchOff() } ListeningStatsStore.shared.start()"

        @Test("the statistics hear the switch both ways: switched off, the other devices leave the sums at once")
        func theStatisticsHearBothWays() throws {
            let files = try Tree.shared.sources()
            let settings = try files.at(Self.settings)
            try Fence.wholeSet(files, offenders: [
                settings.replacing("ListeningStatsStore.shared.start()", with: "if on { ListeningStatsStore.shared.start() }"),
            ]) { files in
                try files.at(Self.settings).squeezed.contains(Self.bothWays) ? [] : ["the statistics hear only one way of the switch"]
            }
        }
    }
}
