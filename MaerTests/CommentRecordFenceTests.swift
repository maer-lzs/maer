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

    /// The comments that quote a spelling they forbid, per file and
    /// spelling, with the number of times the comments carry it.
    nonisolated static let quotedPlaces: [String: [String: Int]] = [
        "ProjectFileIntegrityTests.swift": [#"\(decided\)"#: 1, #"x²·"#: 1],
    ]

    /// Whether the comments of a test file carry the spelling other than its
    /// quoted places allow: one more is a record, one fewer a quoted place
    /// that is gone.
    nonisolated static func offends(_ name: String, _ text: String, spelling: String) -> Bool {
        count(spelling, in: text) != quotedPlaces[name]?[spelling, default: 0] ?? 0
    }

    /// How often the comments of a source carry the spelling, read as
    /// `records` reads them.
    nonisolated static func count(_ spelling: String, in text: String) -> Int {
        let comments = commentText(of: text)
        var found = 0
        var from = comments.startIndex
        while from < comments.endIndex,
              let hit = comments.range(of: spelling, options: .regularExpression, range: from..<comments.endIndex) {
            guard !hit.isEmpty else { break }
            found += 1
            from = hit.upperBound
        }
        return found
    }

    @Test("no comment in the tests records a decision, an answered question or the package it came from",
          .needsTheTests, arguments: recordSpellings)
    func noTestCommentRecordsADecision(spelling: String) throws {
        let files = ProjectFileIntegrityTests.sourceTexts(in: ["MaerTests", "MaerUITests"])
        try #require(files.count > 100, "the fence read no test file")
        let offenders = files.filter { Self.offends($0.name, $0.text, spelling: spelling) }.map(\.name)
        #expect(offenders.isEmpty, "a comment in the tests records \(spelling): \(offenders)")
    }

    /// The fence reads the files that quote spellings too, each quoted place
    /// counted: a record beside a quoted place is caught.
    @Test("a record in a file that quotes spellings is caught, its quoted places are not")
    func aRecordBesideAQuotedPlaceIsCaught() {
        let quoted = "let a = 1\n    /// and a decision mark (`(decided)`). Each tells a stranger nothing.\nlet b = 2"
        #expect(!Self.offends("ProjectFileIntegrityTests.swift", quoted, spelling: #"\(decided\)"#))
        #expect(Self.offends("ProjectFileIntegrityTests.swift", quoted + "\n    // Kept (decided) last week.",
                             spelling: #"\(decided\)"#), "a second (decided) in the quoting file passes")
        #expect(Self.offends("ProjectFileIntegrityTests.swift", quoted + "\n    /// Decided: the row stays.",
                             spelling: #"\bdecided:"#), "another spelling in the quoting file passes")
        #expect(Self.offends("CommentRecordFenceTests.swift", "    // His call, not ours.", spelling: #"\bhis call\b"#),
                "a record in this file passes")
        #expect(Self.offends("ProjectFileIntegrityTests.swift", "let a = 1", spelling: #"x²·"#),
                "a quoted place that is gone still stands")
    }

    /// Whether the comments of a source record the spelling, as the fence reads them.
    nonisolated static func records(_ spelling: String, in text: String) -> Bool {
        commentText(of: text).range(of: spelling, options: .regularExpression) != nil
    }

    /// The comment lines of a source, joined and lower case.
    nonisolated static func commentText(of text: String) -> String {
        text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("//") }
            .map { $0.drop(while: { $0 == "/" }).trimmingCharacters(in: .whitespaces) }
            .joined(separator: " ")
            .lowercased()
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
