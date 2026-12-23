// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// The form the source readers of the tests bring code into, comments out and
    /// every run of whitespace one space, is written once (`SourceText`); a test
    /// file does not spell it out again.
    @Suite struct SqueezeOnceFenceTests {
        private static let copy = Pattern(#"stripped\([^=]*?\.split\(whereSeparator:(\{\$0\.isWhitespace\}|\\\.isWhitespace)\)\.joined\(separator:""\)"#)

        @Test("no test file writes the squeezed form itself")
        func theSqueezeIsWrittenOnce() throws {
            // The one form itself is the one exception.
            let files = try Tree.shared.files(in: ["MaerTests"]).filter { $0.name != "SourceReaders.swift" }
            Fence.eachFile(files, offenders: [
                "let a = SourceText.stripped(t).split(whereSeparator: { $0.isWhitespace }).joined(separator: \" \")",
                "let a = SourceText.stripped(try String(contentsOf: u,\n    encoding: .utf8))\n  .split(whereSeparator:   \\.isWhitespace)\n  .joined(separator: \" \")",
            ].map { TreeFile.planted($0, at: "MaerTests/Planted.swift") }) { file in
                Self.copy.matches(in: file.dense).map { "a copy of the squeezed form: \($0[0].prefix(80))" }
            }
            // Without the comments taken out it is another form.
            let other = TreeFile.planted("let a = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: \" \")")
            #expect(!Self.copy.isFound(in: other.dense))
        }
    }
}
