// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What a carrier forgets when its zone is gone is one fact, asked by the
    /// round every carrier runs on.
    @Suite struct CloudZoneFenceTests {
        /// The file of the rule and the file of the round.
        static let owners: Set<String> = ["CloudZoneDatabase.swift", "CloudZoneRound.swift", "CloudStandDatabase.swift"]

        @Test("no source keeps its own forgetting of a zone or judges a gone zone itself")
        func theForgettingIsWrittenOnce() throws {
            let offenders = [
                TreeFile(path: "Sources/Networking/X.swift", text: "private func forgetZone(by caller: String) {}"),
                TreeFile(path: "Sources/Networking/Y.swift", text: "if failure == .zoneGone { token = nil }"),
                TreeFile(path: "Sources/Networking/Z.swift", text: "CloudZoneForgetting.forget(zoneReady: &a, token: &b)"),
            ]
            Fence.eachFile(try Tree.shared.sources(), offenders: offenders) { file in
                var found: [String] = []
                if file.code.contains("func forgetZone(") { found.append("keeps its own forgetting") }
                if !Self.owners.contains(file.name) {
                    if file.code.contains(".zoneGone") { found.append("judges a gone zone itself") }
                    if file.code.contains("CloudZoneForgetting.forget(") { found.append("forgets a zone beside the round") }
                }
                return found
            }
        }
    }
}
