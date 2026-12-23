// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// What the test harness leaves is never a person's choice, and the harness
    /// never reaches a real server.
    @Suite struct HarnessSeedFenceTests {
        private static let prefix = Pattern(#"static let (\w+Prefix) = ""#)
        private static let list = Pattern(#"static let familyPrefixes = \[([^\]]*)\]"#)

        /// A family the question for a seed does not strip lets the seeds of
        /// that family in.
        static func unlistedFamilies(in file: TreeFile) -> [String] {
            let declared = prefix.matches(in: file.code).map { $0[1] }
            guard declared.count >= 10, let listed = list.matches(in: file.code).first?[1] else {
                return ["\(declared.count) families were read, or no list"]
            }
            let names = Set(listed.split { !$0.isLetter }.map(String.init))
            return declared.filter { !names.contains($0) }.map { "\($0) is not in familyPrefixes" }
        }

        @Test("every family of the choices stands in the list the question for a seed strips")
        func everyFamilyPrefixIsStripped() throws {
            let choices = try Tree.shared.file("Sources/Models/UserChoiceSync.swift")
            Fence.eachFile([choices], offenders: [
                choices.replacing("static let familyPrefixes", with: "static let newPrefix = \"new.\"\nstatic let familyPrefixes"),
                choices.replacing(", knownServerPrefix,", with: ","),
            ], rule: Self.unlistedFamilies)
        }

        /// What the call does is shown by a test of the app; the seed itself
        /// writes into the app's session and is not run there.
        @Test("a seeded start sets the server of the harness")
        func theSeedSetsItsOwnServer() throws {
            let seed = try Tree.shared.file("Sources/UITestSeed.swift")
            let call = "setOwnServer(auth: session.authViewModel, client: session.apiClient)"
            Fence.eachFile([seed], offenders: [seed.replacing(call, with: ""), seed.replacing("func applyIfRequested()", with: "func other()")]) { file in
                file.declaration("static func applyIfRequested()")?.contains(call) == true ? [] : ["the seed keeps the server the simulator holds"]
            }
        }

        private static let host = Pattern(#"(?<![A-Za-z0-9-])([A-Za-z0-9-]+\.)*maer\.fm\b"#)

        @Test("the test data names no host of the service but the demo")
        func theHarnessNamesNoProductionHost() throws {
            let seed = try Tree.shared.file("Sources/UITestSeed.swift")
            Fence.eachFile([seed], offenders: ["https://maer.fm/x", "https://sync.maer.fm"].map { seed.appending("\nlet x = \"\($0)\"") }) { file in
                Self.host.matches(in: file.code).map { $0[0] }.filter { $0 != "demo.maer.fm" }.map { "the host \($0)" }
            }
        }
    }
}
