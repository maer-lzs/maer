// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A comment says what the code does and why it technically must. Who settled
    /// it, the commit or plan it came from and an exception to a rule stand in the
    /// history, not in the code.
    @Suite struct CommentRecordFenceTests {
        /// The spellings of a record, as patterns over the lower case text of
        /// the comments.
        static let spellings = [
            #"\(decided\)"#, #"\bdecided:"#, #"5219a7"#, #"plan `"#, #"rule 5 exception"#, #"the user's decision"#,
            #"the user's rule"#, #"the user named"#, #"\bhis rule\b"#, #"\bhis call\b"#, #"x²·"#, #"product rule of"#,
            #"\bquestion \d+(, answered|\))"#, #"since question \d+"#, #"entschieden"#, #"\bpackage \d+, points? \d+"#,
        ]

        static let patterns = spellings.map { Pattern($0) }

        /// An invented comment for each spelling, in the same order.
        static let inventedRecords = [
            "// Kept as is (decided) last week.", "/// Decided: the row stays.", "// See 5219a7 for the reason.",
            "// From plan `B` of the slice.", "// A rule 5 exception, on purpose.", "// The user's decision, kept.",
            "// The user's rule here.", "// As the user named it.", "// His rule says so.", "// His call, not ours.",
            "// Weighs x²·y as before.", "// The product rule of the row.",
            "/// Question 53, answered A: the sheet closes.", "// 4 since question 50: the page says it.",
            "// Stays here (ENTSCHIEDEN, in the round).", "/// Package 6, points 8 to 17: providers that write.",
        ]

        /// The comment lines of a file, joined and in lower case.
        static func comments(of file: TreeFile) -> String {
            file.text.split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("//") }
                .map { $0.drop { $0 == "/" }.trimmingCharacters(in: .whitespaces) }
                .joined(separator: " ")
                .lowercased()
        }

        /// Each spelling the comments of a file carry, with how often.
        static func records(in file: TreeFile) -> [String] {
            let comments = comments(of: file)
            return patterns.compactMap { pattern in
                let found = pattern.count(in: comments)
                return found == 0 ? nil : "\(pattern.text) \(found) times"
            }
        }

        @Test("no comment in the app records a decision, a commit or a rule exception")
        func noCommentRecordsADecision() throws {
            try Fence.eachFile(Tree.shared.shipped(), offenders: Self.inventedRecords.map { TreeFile.planted("let a = 1\n    \($0)\nlet b = 2") },
                               rule: Self.records)
        }

        @Test("no comment in the tests records a decision, an answered question or the package it came from")
        func noTestCommentRecordsADecision() throws {
            try Fence.eachFile(Tree.shared.files(in: ["MaerTests", "MaerUITests", "tools/fences"]), offenders: [
                .planted("    // His call, not ours.", at: "MaerTests/Planted.swift"),
                .planted("    // Kept (decided) last week.", at: "MaerTests/Planted.swift"),
                .planted("    /// Decided: the row stays.", at: "MaerTests/Planted.swift"),
            ], rule: Self.records)
        }

        @Test("every spelling catches its own invented comment; code and a heading stay out")
        func everySpellingCatches() {
            #expect(Self.patterns.count == Self.inventedRecords.count)
            for (pattern, invented) in zip(Self.patterns, Self.inventedRecords) {
                #expect(pattern.isFound(in: Self.comments(of: .planted(invented))), "\(pattern.text) misses \(invented)")
            }
            #expect(Self.records(in: .planted(#"let s = "decided: yes""#)).isEmpty)
            #expect(Self.records(in: .planted("    // MARK: - Question 1: hits")).isEmpty)
        }
    }
}
