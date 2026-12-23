// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// An action of the person on a server that failed is said with its
    /// code: whoever runs one through `ActionRefusal.of` keeps every refusal
    /// it gets and shows it through the one alert.
    @Suite struct ActionRefusalFenceTests {
        /// What a surface leaves out, by the text of its file.
        static func gaps(in file: TreeFile) -> [String] {
            let code = file.squeezed
            var gaps: [String] = []
            if code.contains("actionFailed = true") { gaps.append("says a failure without its code") }
            let asked = code.matches(of: #/\bActionRefusal\.of\(/#).count
            guard asked > 0 else { return gaps }
            let kept = code.matches(of: #/\b\w+ = refusal\b/#).count
            if kept != asked { gaps.append("runs \(asked) actions and keeps \(kept) refusals") }
            if !code.contains(".actionFailedAlert($") { gaps.append("shows no refusal") }
            return gaps
        }

        @Test("every surface keeps each refusal it gets and shows it through the one alert")
        func everyRefusalIsShown() throws {
            let files = try Tree.shared.sources()
            #expect(files.filter { $0.squeezed.contains("ActionRefusal.of(") }.count >= 2, "the fence found too few surfaces")
            let action = #"if let refusal = await ActionRefusal.of("x", logger: .music, { try await x() }) { "#
            Fence.eachFile(files, offenders: [
                action + "actionRefusal = refusal }",
                action + "print(refusal) } .actionFailedAlert($actionRefusal)",
                "catch { actionFailed = true }",
            ].map { TreeFile(path: "Sources/Views/X.swift", text: $0) }, rule: Self.gaps)
        }
    }
}
