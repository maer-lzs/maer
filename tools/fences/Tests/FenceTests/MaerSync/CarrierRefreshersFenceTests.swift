// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// The next carrier cannot be forgotten by the push and by the scene
    /// coming back: every carrier signs in to the one register, and both
    /// occasions ask the register instead of naming a carrier.
    @Suite struct CarrierRefreshersFenceTests {
        /// Who drives a zone of CloudKit, or the service's session.
        static func isCarrier(_ file: TreeFile) -> Bool {
            file.code.contains("CloudZoneRound(database:") || file.code.contains("final class MaerSyncSession")
        }

        @Test("every carrier of a zone and the service sign in to the register")
        func everyCarrierSignsIn() throws {
            let carriers = try Tree.shared.sources().filter { Self.isCarrier($0) }
            #expect(carriers.count >= 5, "the four CloudKit carriers and the service are found")
            Fence.eachFile(carriers, offenders: [
                TreeFile(path: "Sources/Networking/FifthCarrier.swift", text: "round = CloudZoneRound(database: database)"),
            ]) { $0.code.contains("CarrierRefreshers.register(self, zone:") ? [] : ["does not sign in: push and scene miss it"] }
        }

        static let app = "Sources/MaerApp.swift"
        static let housekeeping = "Sources/ViewModels/AppHousekeeping.swift"

        @Test("the push and the scene coming back ask the register, and the push names no carrier")
        func bothOccasionsAskTheRegister() throws {
            let files = try Tree.shared.files([Self.app, Self.housekeeping])
            let (app, housekeeping) = (files[0], files[1])
            try Fence.wholeSet(files, offenders: [
                app.replacing("CarrierRefreshers.refresh(zone:", with: "nobody("),
                app.appending("\nPodcastCloudSync.shared.pull(by: \"push\")"),
                housekeeping.replacing("CarrierRefreshers.refreshAll(", with: "nobody("),
            ]) { files in
                var findings: [String] = []
                let app = try files.at(Self.app).code
                if !app.contains("CarrierRefreshers.refresh(zone:") { findings.append("the push does not ask the register") }
                if app.contains(".pull(by: \"push\")") { findings.append("the push names one carrier") }
                if !(try files.at(Self.housekeeping).code.contains("CarrierRefreshers.refreshAll(by: \"scene active\")")) {
                    findings.append("the scene coming back does not ask the register")
                }
                return findings
            }
        }
    }
}
