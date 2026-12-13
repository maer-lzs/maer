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
        #"\bquestion \d+(, answered|\))"#, #"since question \d+"#, #"entschieden"#, #"\bpackage \d+, points? \d+"#,
    ]

    @Test("no comment in the app records a decision, a commit or a rule exception",
          .needsTheSources, arguments: recordSpellings)
    func noCommentRecordsADecision(spelling: String) {
        var offenders: [String] = []
        for (name, text) in ProjectFileIntegrityTests.sourceTexts() where Self.records(spelling, in: text) {
            offenders.append(name)
        }
        #expect(offenders.isEmpty, "a comment records \(spelling): \(offenders)")
    }

    /// The two files that read comments for records quote the spellings
    /// they forbid, so they stand outside the reading of the tests.
    nonisolated static let quotingFences: Set = ["CommentRecordFenceTests.swift", "ProjectFileIntegrityTests.swift"]

    @Test("no comment in the tests records a decision, an answered question or the package it came from",
          .needsTheTests, arguments: recordSpellings)
    func noTestCommentRecordsADecision(spelling: String) throws {
        let files = ProjectFileIntegrityTests.sourceTexts(in: ["MaerTests", "MaerUITests"])
        try #require(files.count > 100, "the fence read no test file")
        let offenders = files.filter { !Self.quotingFences.contains($0.name) && Self.records(spelling, in: $0.text) }.map(\.name)
        #expect(offenders.isEmpty, "a comment in the tests records \(spelling): \(offenders)")
    }

    /// Whether the comments of a source record the spelling, as the fence reads them.
    nonisolated static func records(_ spelling: String, in text: String) -> Bool {
        let comments = text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("//") }
            .map { $0.drop(while: { $0 == "/" }).trimmingCharacters(in: .whitespaces) }
            .joined(separator: " ")
            .lowercased()
        return comments.range(of: spelling, options: .regularExpression) != nil
    }

    /// An invented comment per spelling that the fence must catch. A pattern
    /// that does not work as a regular expression finds nothing, silently;
    /// this is what makes that loud.
    nonisolated static let inventedRecords = [
        "// Kept as is (decided) last week.", "/// Decided: the row stays.", "// See 5219a7 for the reason.",
        "// From plan `B` of the slice.", "// A rule 5 exception, on purpose.", "// The user's decision, kept.",
        "// The user's rule here.", "// As the user named it.", "// His rule says so.", "// His call, not ours.",
        "// Weighs x²·y as before.", "// The product rule of the row.",
        "/// Question 53, answered A: the sheet closes.", "// 4 since question 50: the page says it.",
        "// Stays here (ENTSCHIEDEN, in the round).", "/// Package 6, points 8 to 17: providers that write.",
    ]

    @Test("every spelling catches an invented comment, and code that is no comment stays out")
    func everySpellingCatches() {
        #expect(Self.recordSpellings.count == Self.inventedRecords.count)
        for (spelling, invented) in zip(Self.recordSpellings, Self.inventedRecords) {
            #expect(Self.records(spelling, in: "let a = 1\n    " + invented + "\nlet b = 2"), "\(spelling) misses \(invented)")
        }
        #expect(!Self.records(#"\bdecided:"#, in: #"let s = "decided: yes""#))
        #expect(!Self.records(#"\bquestion \d+(, answered|\))"#, in: "    // MARK: - Question 1: hits"))
    }
}
#endif
