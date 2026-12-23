// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What the carriers share is written once: the round of a zone, the
    /// chain of the sends, and the rule for rows the start could not read.
    @Suite struct CloudCarrierFenceTests {
        /// Per file, how often its code names the token.
        static func places(of token: String, in files: [TreeFile]) -> [String: Int] {
            var out: [String: Int] = [:]
            for file in files {
                let count = file.code.components(separatedBy: token).count - 1
                if count > 0 { out[file.name, default: 0] += count }
            }
            return out
        }

        @Test("a zone is asked for its pages and for its push in one place, the shared round")
        func oneRoundAsksTheZone() throws {
            let files = try Tree.shared.sources()
            Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/X.swift", text: "page = try await database.changes(since: token)"),
                TreeFile(path: "Sources/X.swift", text: "try await round.database.ensureSubscription()"),
                TreeFile(path: "Sources/Networking/CloudZoneRound.swift", text: ""),
            ]) { files in
                ["database.changes(since:", "database.ensureSubscription()"].compactMap { token in
                    let places = Self.places(of: token, in: files)
                    return places == ["CloudZoneRound.swift": 1] ? nil : "\(token) stands in \(places)"
                }
            }
        }

        @Test("every carrier that writes to the cloud sends through the one chain, none builds its own")
        func everyCarrierSendsThroughTheChain() throws {
            let writers = try Tree.shared.sources().filter { $0.code.contains("database.modify(") }
            #expect(writers.count == 4, "the cloud writers are not the four carriers: \(writers.map(\.name))")
            let chain = "private let sends = SendChain()\nawait sends.run { }\ntry await round.database.modify(save: records)"
            Fence.eachFile(writers, offenders: [
                TreeFile(path: "Sources/X.swift", text: "try await round.database.modify(save: records)"),
                TreeFile(path: "Sources/X.swift", text: chain + "\nprivate var sending: Task<Int, Never>?"),
                TreeFile(path: "Sources/X.swift", text: chain + "\nlet sends = SendChain()"),
            ]) { file in
                let code = file.code.filter { !$0.isWhitespace }
                func count(_ token: String) -> Int { code.components(separatedBy: token).count - 1 }
                let chained = count("letsends=SendChain()") == 1 && count("sends.run{") == 1 && count("Task<Int,Never>?") == 0
                return chained ? [] : ["sends beside the one chain"]
            }
        }

        @Test("every carrier states the rule for unread rows in the one place")
        func everyCarrierForgetsUntilRead() throws {
            let files = try Tree.shared.sources()
            Fence.wholeSet(files, offenders: [
                TreeFile(path: "Sources/Networking/CloudKitStatsCarrier.swift", text: ""),
                TreeFile(path: "Sources/X.swift", text: "rows.whenRead { self.take() }"),
                TreeFile(path: "Sources/X.swift", text: "read.merging(mine) { _, run in run }"),
            ]) { files in
                var findings: [String] = []
                let rule = Self.places(of: ".forgetUntilRead(", in: files)
                if rule != ["CloudKitStandCarrier.swift": 1, "CloudKitPlaylistCarrier.swift": 1, "CloudKitStatsCarrier.swift": 1,
                            "CloudKitChoiceCarrier.swift": 1, "MaerSyncCarriers.swift": 2] {
                    findings.append("the rule is asked in \(rule)")
                }
                // The stamps of the choices wait for their rows too, but
                // hold no token or version to forget.
                let waits = Self.places(of: ".whenRead", in: files)
                if waits != ["UserChoiceCloudSync.swift": 2] { findings.append("somebody waits for rows past the rule: \(waits)") }
                let merges = Self.places(of: "in run }", in: files)
                if merges != ["CarrierRows.swift": 1] { findings.append("somebody merges read rows alone: \(merges)") }
                return findings
            }
        }
    }
}
