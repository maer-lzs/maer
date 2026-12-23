// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The types that exist in Debug builds only. A reference outside their own
    /// file sits inside an `#if DEBUG` block, or the Release archive fails while
    /// every Debug run stays green.
    @Suite struct DebugOnlySeedFenceTests {
        static let types = ["UITestSeed", "FrameProbe", "BookmarkMeasure"]

        /// A home file leaves Release only when all its code sits in one block.
        static func isWhollyDebug(_ file: TreeFile) -> Bool {
            let lines = file.codeLines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return lines.first == "#if DEBUG" && lines.last == "#endif"
                && lines.dropFirst().dropLast().reduce(into: (depth: 1, closed: false)) { state, line in
                    if line.hasPrefix("#if ") { state.depth += 1 }
                    if line.hasPrefix("#endif") { state.depth -= 1 }
                    if state.depth == 0 || (state.depth == 1 && line.hasPrefix("#else")) { state.closed = true }
                }.closed == false
        }

        /// The lines that name one of the types outside a DEBUG block. A line is
        /// guarded when any open `#if` around it names DEBUG.
        static func unguardedLines(in file: TreeFile) -> [Int] {
            guard types.contains(where: { file.text.contains($0) }) else { return [] }
            var guards: [Bool] = []
            var found: [Int] = []
            for (index, raw) in file.lines.enumerated() {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("#if ") {
                    guards.append(line.contains("DEBUG") && !line.contains("!DEBUG"))
                } else if line.hasPrefix("#else") {
                    if let last = guards.last { guards[guards.count - 1] = !last && line.contains("DEBUG") }
                } else if line.hasPrefix("#endif") {
                    _ = guards.popLast()
                } else if !line.hasPrefix("//"), types.contains(where: { line.contains($0) }), !guards.contains(true) {
                    found.append(index + 1)
                }
            }
            return found
        }

        static func findings(in file: TreeFile) -> [String] {
            if types.contains(where: { file.name == "\($0).swift" }) {
                return isWhollyDebug(file) ? [] : ["not wholly #if DEBUG"]
            }
            return unguardedLines(in: file).map { "line \($0) names a debug type" }
        }

        @Test("a debug-only type is named outside its file only behind #if DEBUG, and its file is one debug block")
        func seedOnlyBehindDebug() throws {
            let sources = try Tree.shared.sources()
            #expect(sources.filter { file in Self.types.contains { file.name == "\($0).swift" } }.count == Self.types.count,
                    "every debug-only type has its own file")
            Fence.eachFile(sources, offenders: [
                .planted("FrameProbe.shared.startIfRequested()"),
                .planted("let x = UITestSeed.isHarness"),
                .planted("#if DEBUG\nlet a = 1\n#else\nlet x = UITestSeed.isHarness\n#endif"),
                .planted("#if DEBUG\nenum UITestSeed {}\n#endif\nlet a = 1", at: "Sources/UITestSeed.swift"),
                .planted("#if DEBUG\nenum UITestSeed {}\n#endif\nlet a = 1\n#if DEBUG\n#endif", at: "Sources/UITestSeed.swift"),
            ], rule: Self.findings)
            for text in ["#if DEBUG\nFrameProbe.shared.startIfRequested()\n#endif", "// UITestSeed in a comment",
                         "#if os(iOS)\n#if DEBUG\nlet x = UITestSeed.isHarness\n#endif\n#endif"] {
                #expect(Self.findings(in: .planted(text)).isEmpty, "\(text)")
            }
        }
    }
}
