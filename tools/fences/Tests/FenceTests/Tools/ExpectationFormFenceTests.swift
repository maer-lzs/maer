// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// An expectation whose condition is a parenthesized optional chain with a
    /// fallback, asked for a property or a method without a comparison, such as
    /// `#expect((a?.b ?? d).isEmpty)`, passes whatever the value is: a fault of
    /// the testing library. Bound to a name first, or compared, the same check
    /// tears as it should.
    @Suite struct ExpectationFormFenceTests {
        private static let head = Pattern(#"#(?:expect|require)\(\s*\("#)
        private static let comparison = Pattern(#"==|!=|<=|>=|\s<\s|\s>\s"#)

        /// The conditions that open with a group, up to their comma on the top
        /// level, where the message follows, or their closing parenthesis.
        static func conditions(in code: String) -> [String] {
            guard head.isFound(in: code) else { return [] }
            var found: [String] = []
            for marker in ["#expect(", "#require("] {
                for part in code.components(separatedBy: marker).dropFirst() {
                    let bytes = Array(part.utf8)
                    guard let start = bytes.firstIndex(where: { $0 != UInt8(ascii: " ") && $0 != UInt8(ascii: "\n") }),
                          bytes[start] == UInt8(ascii: "("), let close = SwiftBrackets.closing(bytes, from: start) else { continue }
                    var depth = 0
                    var end = close + 1
                    var inString = false
                    while end < bytes.count {
                        let byte = bytes[end]
                        if byte == UInt8(ascii: "\"") { inString.toggle() }
                        if !inString {
                            if byte == UInt8(ascii: "(") || byte == UInt8(ascii: "[") { depth += 1 }
                            if byte == UInt8(ascii: ")") || byte == UInt8(ascii: "]") { depth -= 1 }
                            if depth < 0 || (depth == 0 && byte == UInt8(ascii: ",")) { break }
                        }
                        end += 1
                    }
                    let group = String(decoding: bytes[start...close], as: UTF8.self)
                    let after = String(decoding: bytes[(close + 1)..<end], as: UTF8.self)
                    if isSilent(group: group, after: after) { found.append(group + after) }
                }
            }
            return found
        }

        /// Whether an optional chain with a fallback stands in the group and
        /// what follows it asks without comparing.
        private static func isSilent(group: String, after: String) -> Bool {
            group.contains("??") && (group.contains("?.") || group.contains("?["))
                && after.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(".") && !comparison.isFound(in: after)
        }

        @Test("no expectation asks an optional chain with a fallback in parentheses without a comparison")
        func noExpectationTakesTheSilentForm() throws {
            // This file spells the form out as samples.
            let files = try Tree.shared.files(in: ["MaerTests", "MaerUITests", "tools"]).filter { $0.name != "ExpectationFormFenceTests.swift" }
            Fence.eachFile(files, offenders: [
                "#expect((restOfB?.unread ?? [:]).isEmpty, \"A's unread row\")",
                "#require((carrier.pots[\"b\"]?.lists ?? [:]).isEmpty)",
                "#expect((set?.ids ?? []).contains(\"x\"))",
                "#expect((map?[\"k\"] ?? []).isEmpty)",
                "#expect(\n    (store?.rows ?? [])\n        .allSatisfy { $0.isRead },\n    \"rows\")",
                "#expect((list?.items ?? []).isSorted)",
            ].map { TreeFile.planted($0, at: "MaerTests/Planted.swift") }) { Self.conditions(in: $0.code) }
            for text in ["#expect(listsAtB.isEmpty, \"A's lists went to B\")",
                         // A cast before the fallback reports: only the chain is silent.
                         "#expect((cloud.storage[key] as? [String: Any] ?? [:]).isEmpty)",
                         "#expect(restOfB?.unread?.shows.map(\\.id) == [\"x\"])",
                         "#expect((set?.ids ?? []).count == 2)", "#expect((a?.b ?? 0) > 1)"] {
                #expect(Self.conditions(in: text).isEmpty, "taken for the silent form: \(text)")
            }
        }
    }
}
