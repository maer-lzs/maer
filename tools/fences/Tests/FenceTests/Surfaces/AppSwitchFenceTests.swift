// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The colour of a switch comes from one type, `AppSwitch`: a style at
    /// the root does not reach a sheet, which is a presentation host of its
    /// own. A bare `Toggle` would wear the accent instead.
    @Suite struct AppSwitchFenceTests {
        @Test("nobody builds a bare Toggle beside AppSwitch")
        func nobodyBuildsABareToggle() throws {
            let files = try Tree.shared.sources().filter { $0.name != "AppSwitch.swift" }
            let offenders = ["Toggle(isOn: $on) { Text(\"x\") }", "Section { Toggle(\"x\", isOn: $on) }"]
                .map { TreeFile(path: "Sources/Views/X.swift", text: $0) }
            func rule(_ file: TreeFile) -> [String] {
                // `sourceToggle(` is a helper's name, not the control.
                file.code.matches(of: /(?:^|[^A-Za-z0-9_])Toggle\(/).map { "a bare Toggle: \($0.output)" }
            }
            Fence.eachFile(files, offenders: offenders, rule: rule)
            #expect(rule(TreeFile(path: "", text: "sourceToggle(source)\nfunc sourceToggle(_ s: Source) {}")).isEmpty)
        }
    }
}
