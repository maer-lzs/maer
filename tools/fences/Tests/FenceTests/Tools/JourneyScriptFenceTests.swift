// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The runner of the journeys gives every server journey an app that never
    /// signed in, each on its own on the freshly erased template, and runs the
    /// journeys on request only when asked. A run of the script starts a
    /// simulator, so the script is read here and not run.
    @Suite struct JourneyScriptFenceTests {
        /// What the script must say, each with what is wrong without it.
        static let lines: [(line: String, without: String)] = [
            ("runs+=(\"-only-testing:MaerUITests/ServerJourneys/$name\")", "a server run takes its journeys together"),
            ("for one in \"${runs[@]}\"; do", "the runs are not taken one by one"),
            ("[[ $n -gt 1 ]] && fresh_template", "a later server journey runs on the app the first one signed in"),
            ("bundle=\"${RESULT%.xcresult}-$n.xcresult\"", "a server journey has no bundle of its own"),
            ("-resultBundlePath \"$bundle\" \"$one\"", "the bundle written is not the one the summary names"),
            ("[[ -e \"$bundle\" ]] && bundles+=(\"$bundle\")", "the summary names a bundle the run never wrote"),
            ("Ergebnis: ${(j: · :)bundles}", "the summary names a bundle of its own"),
            ("skip=(-skip-testing:MaerUITests/ServerJourneys -skip-testing:MaerUITests/OnRequestJourneys)", "a run without asking takes the journeys on request"),
            ("if [[ \"${MAER_JOURNEY_ON_REQUEST:-0}\" == 1 ]]; then", "the journeys on request run unasked"),
            ("only=(\"-only-testing:MaerUITests/OnRequestJourneys\")", "the journeys on request do not run alone"),
        ]

        static func faults(in script: TreeFile) -> [String] {
            let code = script.lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }.joined(separator: "\n")
            var found = lines.filter { !code.contains($0.line) }.map(\.without)
            let fresh = code.components(separatedBy: "fresh_template() {").dropFirst().first?.prefix { $0 != "}" } ?? ""
            if !fresh.contains("xcrun simctl erase \"$udid\"") { found.append("fresh_template does not erase the template") }
            if code.components(separatedBy: "simctl erase").count != 2 { found.append("the template is erased past fresh_template") }
            return found
        }

        @Test("each server journey runs alone on a freshly erased template, a journey on request only when asked")
        func theJourneysRunApart() throws {
            let script = try Tree.shared.file("scripts/journeys.sh")
            Fence.eachFile([script], offenders: Self.lines.map { script.replacing($0.line, with: "true") } + [
                script.replacing("simctl erase", with: "simctl boot"), script.appending("\nxcrun simctl erase \"$udid\"\n"),
            ], rule: Self.faults)
        }
    }
}
