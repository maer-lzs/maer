// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A comment says what the code does and why it technically must. It does
/// not record who decided it, a commit or a plan it came from, or an
/// exception to a rule: those stand in the history, not in the code.
struct CommentRecordFenceTests {
    /// The spellings of a record in a comment, as patterns over the
    /// lowercased comment text.
    nonisolated static let recordSpellings = [
        #"\(decided\)"#, #"\bdecided:"#, #"5219a7"#, #"plan `"#, #"rule 5 exception"#, #"the user's decision"#,
        #"the user's rule"#, #"the user named"#, #"\bhis rule\b"#, #"\bhis call\b"#, #"x²·"#, #"product rule of"#,
    ]

    @Test("no comment in the app records a decision, a commit or a rule exception",
          .needsTheSources, arguments: recordSpellings)
    func noCommentRecordsADecision(spelling: String) {
        var offenders: [String] = []
        for (name, text) in ProjectFileIntegrityTests.sourceTexts() {
            let comments = text.split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("//") }
                .map { $0.drop(while: { $0 == "/" }).trimmingCharacters(in: .whitespaces) }
                .joined(separator: " ")
                .lowercased()
            if comments.range(of: spelling, options: .regularExpression) != nil { offenders.append(name) }
        }
        #expect(offenders.isEmpty, "a comment records \(spelling): \(offenders)")
    }
}
#endif
