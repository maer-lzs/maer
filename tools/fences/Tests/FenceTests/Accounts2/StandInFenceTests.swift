// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A server of a test that goes down in the middle of a case keeps its
    /// port: stopped, the port is free, and another process may answer the
    /// next request in its place.
    @Suite struct StandInFenceTests {
        @Test("a stand-in that lapses in a case is stopped only at its end")
        func aLapsingStandInIsNotStopped() throws {
            let stops = "        server.lapse()\n        server.stop()\n"
            let atTheEnd = "        defer { server.stop() }\n        server.lapse()\n"
            func early(in file: TreeFile) -> [String] {
                let names = Set(file.code.matches(of: #/(\w+)\.lapse\(\)/#).map { String($0.output.1) })
                return file.codeLines.map(String.init).filter { line in
                    !line.contains("defer") && names.contains { line.trimmingCharacters(in: .whitespaces).hasPrefix("\($0).stop()") }
                }
            }
            let tests = try Tree.shared.files(in: ["MaerTests"])
            #expect(tests.contains { $0.code.contains(".lapse()") }, "no test lets a stand-in lapse")
            #expect(early(in: TreeFile(path: "MaerTests/X.swift", text: atTheEnd)).isEmpty, "the stop at the end is no finding")
            Fence.eachFile(tests, offenders: [TreeFile(path: "MaerTests/X.swift", text: stops)], rule: early)
        }
    }
}
