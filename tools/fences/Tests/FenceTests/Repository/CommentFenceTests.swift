// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A comment speaks to a stranger: English, about the code, without the
    /// history of a change and without a shorthand only its writers know.
    @Suite struct CommentFenceTests {
        private static func planted(_ text: String) -> TreeFile { TreeFile(path: "Sources/X.swift", text: text) }

        /// The findings of a rule over every comment of a file.
        private static func findings(_ file: TreeFile, _ hits: (String) -> [String]) -> [String] {
            CommentReader.comments(of: file).flatMap { comment in hits(comment.text).map { "line \(comment.line): \($0)" } }
        }

        @Test("no order shorthand and no note of a settlement stands in a comment of the app")
        func commentsCarryNoOrderShorthands() throws {
            try Fence.eachFile(Tree.shared.shipped(), offenders: [
                Self.planted("/// R58: the shelves are asked"),
                Self.planted("let a = 1 // Auftrag K settled it"),
                Self.planted("/// the column (decided 23.10.2026), and the scopes"),
                Self.planted("// the column\n// (decided\n// 23.10.2026) and the scopes"),
            ]) { file in
                Self.findings(file, CommentReader.orderShorthands)
                    + CommentReader.decisionNotesAcrossLines(of: file).map { "line \($0.line), across lines: \($0.hit)" }
            }
        }

        @Test("no letter shorthand stands in a comment of the app")
        func letterShorthandsOnlyFall() throws {
            try Fence.eachFile(Tree.shared.shipped(), offenders: [Self.planted("/// F5b-4 and E83 hold it")]) { file in
                Self.findings(file, CommentReader.letterShorthands)
            }
        }

        /// A test names a fixture or plants the very shape a fence counts,
        /// and does so in backticks.
        @Test("no letter shorthand stands in a comment of the tests outside backticks")
        func letterShorthandsStayOutOfTheTests() throws {
            try Fence.eachFile(TestCode.files(), offenders: [Self.planted("// `B1` has no stamp, T46 does")]) { file in
                Self.findings(file) { CommentReader.letterShorthands(in: CommentReader.withoutCodeSpans($0)) }
            }
        }

        @Test("the comments of the app are English")
        func appCommentsAreEnglish() throws {
            try Fence.eachFile(Tree.shared.shipped(), offenders: [Self.planted("// tragbar, weil eine Datei fehlt")]) { file in
                Self.findings(file, CommentReader.germanWords)
            }
        }

        /// The name of each `@Test` and `@Suite`: the first string right
        /// after the bracket.
        static func testNames(in file: TreeFile) -> [(line: Int, name: String)] {
            file.lines.enumerated().flatMap { index, line -> [(line: Int, name: String)] in
                guard line.contains("@Test(\"") || line.contains("@Suite(\"") else { return [] }
                return CodeReader.groups(#"@(?:Test|Suite)\("((?:[^"\\]|\\.)*)""#, in: line).map { (line: index + 1, name: $0[1]) }
            }
        }

        @Test("the comments and the names of the tests are English, without the number of a work package")
        func testCommentsAndNamesAreEnglish() throws {
            // Joined at run time, so no fence reads it as a name of this file.
            let name = Self.planted("@" + #"Suite("eine Suite") struct S {"#)
            try Fence.eachFile(TestCode.files(), offenders: [
                name, Self.planted("// bleibt so"), Self.planted("// MARK: - Teil 2: grid sort"),
            ]) { file in
                Self.findings(file) { CommentReader.germanWords(in: $0) + CommentReader.workPackageNumbers(in: $0) }
                    + Self.testNames(in: file).flatMap { line, name in
                        CommentReader.germanWords(in: name.replacingOccurrences(of: "\\\"", with: "\"")).map { "line \(line), name: \($0)" }
                    }
            }
        }

        @Test("the reader of the names takes the first string of a test and a suite")
        func testNamesReadTheFirstString() {
            let text = [
                "@" + #"Suite("eine Suite") struct S {"#,
                "@" + #"Test("the name \"mit\" a quote", .needsTheTests, arguments: ["und"])"#,
                #"#expect(x, "not a name")"#,
            ].joined(separator: "\n")
            #expect(Self.testNames(in: Self.planted(text)).map(\.name) == ["eine Suite", #"the name \"mit\" a quote"#])
            #expect(CommentReader.germanWords(in: #"the name "mit" a quote"#).isEmpty, "a quoted word inside a name is content")
        }

        @Test("no comment of the tests notes a settlement")
        func testCommentsLoseDecisionWords() throws {
            try Fence.wholeSet(TestCode.files(), offenders: [Self.planted("/// a named Ausnahme for the header")]) { files in
                let counts = CodeReader.counts(files) { file in
                    CommentReader.comments(of: file).count { !CommentReader.decisionWords(in: $0.text).isEmpty }
                        + CommentReader.decisionNotesAcrossLines(of: file).count
                }
                return StockDrift.findings(counts: counts, stock: [:])
            }
        }

        // MARK: Names and messages

        /// The first string of a name or a message, right after the bracket
        /// or after the first comma when the part before holds no string.
        static let labelPattern =
            #"(?:@Test|@Suite|#expect|#require|Issue\.record)\((?:[^"\n]*?,\s*)?"((?:[^"\\]|\\.)*)""#

        /// A commit, a mark with a number, a word with a number or a letter,
        /// or a short capital word, each before a colon at the start.
        static let shorthandPattern =
            #"^(?:[A-Za-z]{1,4}-?[0-9][0-9A-Za-z]*(?:-[0-9A-Za-z]+)*|[A-Z]{1,4}(?:-[0-9A-Za-z]+)+|[0-9a-f]{7,}|[A-Z][a-z]+ [0-9A-Z][0-9a-z]{0,2}|[A-Z]{2,4})(?: [A-Z0-9][0-9A-Za-z]{0,2})*:(?=\s|$)"#

        static let historyPattern = #"(?i:auflage|abnahme|nachbesserung)|(?<![A-Za-z])K-[A-Z0-9]"#

        /// Short capital words in front that name the thing, each with why.
        static let shorthandsOfTheThing: [String: String] = [
            "ABS": "the service the names are read from",
            "CH": "the country whose city names are merged",
            "SRT": "the transcript format the cues are read in",
            "VTT": "the transcript format the cues are read in",
        ]

        static func historyMarks(in label: String) -> [String] {
            CodeReader.matches(shorthandPattern, in: label).filter { shorthandsOfTheThing[String($0.dropLast())] == nil }
                + CodeReader.matches(historyPattern, in: label)
        }

        static func labels(in file: TreeFile) -> [(line: Int, label: String)] {
            file.lines.enumerated().flatMap { index, line -> [(line: Int, label: String)] in
                guard line.contains("\""), ["@Test(", "@Suite(", "#expect(", "#require(", "Issue.record("].contains(where: line.contains) else { return [] }
                return CodeReader.groups(labelPattern, in: line).map { (line: index + 1, label: $0[1]) }
            }
        }

        @Test("the names and messages of the tests name the thing, without a shorthand in front and without history")
        func testLabelsNameTheThing() throws {
            let label = Self.planted("    @" + #"Test("S3: a")"#)
            let message = Self.planted("    #" + #"expect(x, "nach K-W4902")"#)
            try Fence.eachFile(TestCode.files(), offenders: [label, message]) { file in
                Self.labels(in: file).filter { !Self.historyMarks(in: $0.label).isEmpty }.map { "line \($0.line): \($0.label.prefix(60))" }
            }
        }

        @Test("the reader of the names catches every noted form and leaves the thing alone")
        func historyMarksReadBothForms() {
            for label in ["W-1: x", "e4bd910: x", "Teil 2: x", "S2b I1: x", "kurz, Abnahme folgt", "nach K-W4902", "TF-9 Z2: x"] {
                #expect(!Self.historyMarks(in: label).isEmpty, "\(label)")
            }
            for label in ["CH: variants merge", "SRT: cues", "Stand 59:00 von 60:00", "Mär Sync: x", "die Regel: x", "Musik: x"] {
                #expect(Self.historyMarks(in: label).isEmpty, "\(label)")
            }
            let text = "    @Test(\"S3: a\")\n    #expect(x, \"I1: b\")\n    #expect(y == \"z\", \"c\")"
            #expect(Self.labels(in: Self.planted(text)).map(\.label) == ["S3: a", "I1: b"])
        }

        // MARK: Plan steps, passes, dashes

        @Test("no step of a plan stands in a comment of the app")
        func planStepsOnlyFall() throws {
            try Fence.eachFile(Tree.shared.shipped(), offenders: [Self.planted("/// the full grid of 3b")]) { file in
                Self.findings(file, CommentReader.planSteps)
            }
        }

        /// The comment lines of the app that name an older pass, per file.
        static let historyShorthandStock: [String: (count: Int, reason: String)] = [
            "PodcastWorkOrder.swift": (3, "written before the fence knew the form"),
            "PlayerView.swift": (2, "written before the fence knew the form"),
            "PodcastNavigation.swift": (2, "written before the fence knew the form"),
            "PodcastSections.swift": (1, "written before the fence knew the form"),
            "PodcastsView.swift": (1, "written before the fence knew the form"),
        ]

        @Test("the comments of the app that name an older pass stand at their stock, file by file")
        func historyShorthandsAreCounted() throws {
            try Fence.wholeSet(Tree.shared.shipped(), offenders: [Self.planted("// since Welle 2 the row")]) { files in
                let counts = CodeReader.counts(files) { file in
                    CommentReader.comments(of: file).count { !CommentReader.historyShorthands(in: $0.text).isEmpty }
                }
                return StockDrift.findings(counts: counts, stock: Self.historyShorthandStock.mapValues(\.count))
            }
        }

        @Test("no description stands over a heading instead of its declaration")
        func aDescriptionStandsAtItsDeclaration() throws {
            try Fence.eachFile(Tree.shared.shipped(), offenders: [Self.planted("/// The line under the title.\n    // MARK: - Pages\n\nfunc open() {}")]) { file in
                CommentReader.descriptionsOverAHeading(in: file.lines).map { "line \($0): a description over a heading" }
            }
            #expect(CommentReader.descriptionsOverAHeading(in: ["/// The line under the title.", "var line: String { a }", "// MARK: - Pages"]).isEmpty)
        }

        /// The first five lines are the licence head, whose wording is fixed.
        @Test("no comment of the app holds two statements together with a dash")
        func commentsCarryNoProseDashes() throws {
            let offender = Self.planted(String(repeating: "\n", count: 5) + "/// one thought \u{2014} and a second one")
            try Fence.eachFile(Tree.shared.shipped(), offenders: [offender]) { file in
                file.lines.enumerated().dropFirst(5)
                    .filter { $0.element.trimmingCharacters(in: .whitespaces).hasPrefix("//") && CommentReader.carriesProseDash($0.element) }
                    .map { "line \($0.offset + 1)" }
            }
        }
    }

    /// The reader of the comments, in both directions.
    @Suite struct CommentReaderTests {
        @Test("a shorthand of an order or a note of a settlement is found in every form", arguments: [
            ("/// R58: die Faecher fragen", ["R58"]),
            ("/// Auftrag K settled it", ["Auftrag"]),
            ("/// genre lists as one (ENTSCHEID 23.09.): a", ["entscheid"]),
            ("/// what the Entscheids say", ["entscheid"]),
            ("/// precision first (X2 Auflage).", ["auflage"]),
            ("/// a named Ausnahme for the header", ["ausnahme"]),
            ("/// the column (decided 23.10.2026), and the scopes", ["decided 23.10."]),
            ("/// follow the account (decision of 03.10.2026, a new start)", ["decision of 03.10.", "(decision"]),
            ("/// Mix form as decided for the rows", ["as decided"]),
            ("/// kept as an exception X12 for now", ["exception X12"]),
            ("/// stays, per Momo", ["per Momo"]),
            ("// the owner of the app did not see it", ["owner of the app"]),
            ("/// stays, per LeChonk and per Kreide", ["per LeChonk", "per Kreide"]),
            ("/// stays (decided 06.09.)", ["decided 06.09."]),
            ("/// kept, decided 2026-11-14 for now", ["decided 2026-11-14"]),
            ("/// Teil 2: the cover of the song", ["Teil 2"]),
            ("/// the refused feed (47-6: typed by hand)", ["47-6"]),
            ("/// `maerSync` (Build 48): the address", ["Build 48"]),
        ])
        func ordersAreFound(line: String, hits: [String]) {
            #expect(CommentReader.orderShorthands(in: line) == hits)
        }

        /// The date written 6.9. passes on purpose: a section number has the
        /// same shape.
        @Test("a section, a range, a name of the outside world and a rule of the code are no order", arguments: [
            "/// the decision, see 3.5. for the rows",
            "/// stays (decided 6.9.)",
            "/// markers like \"Teil 3 von 5\" and `Teil 3`",
            "/// the heartbeat of the claim, decided by its own rule",
            "/// the decision follows the number, 3 per second",
            "/// `previous`: the owner of the device's stock before",
            "/// Wikidata P154 first",
            "/// the row shows twelve tiles",
            "/// answers in 0,99-1,49 s, a year 1999-2001",
            "/// mechanics never note (A27-3)",
        ])
        func noOrders(line: String) {
            #expect(CommentReader.orderShorthands(in: line).isEmpty)
        }

        @Test("a note split by a line break is one note, at its first line, also in a block between stars")
        func notesAcrossLines() {
            func notes(_ text: String) -> [String] { CommentReader.decisionNotesAcrossLines(in: text).map { "\($0.line) \($0.hit)" } }
            #expect(notes("/*\n the column (decided\n 23.10.2026) and more\n */") == ["1 decided 23.10."])
            #expect(notes("// the column\n// (decided\n// 23.10.2026) and the scopes") == ["1 decided 23.10."])
            #expect(notes("/// the column (decided 23.10.2026)\n/// and the scopes").isEmpty, "a note on one line is counted there")
            #expect(notes("// the column, decided\nlet x = 1\n// 23.10.2026 is a date").isEmpty, "code ends the passage")
        }

        @Test("the comment of a line: behind code yes, inside a string of any form no")
        func theCommentPart() {
            #expect(CommentReader.commentPart(of: "    record(query)   // dedupe") == "// dedupe")
            #expect(CommentReader.commentPart(of: #"let u = "http://host/E83" // plain"#) == "// plain")
            #expect(CommentReader.commentPart(of: #"let s = "a // E83 inside a string""#) == nil)
            #expect(CommentReader.commentPart(of: #"let q = "\"" // R1 after an escaped quote"#) == "// R1 after an escaped quote")
            #expect(CommentReader.commentPart(of: ##"let d = Data(#"["https://a.example/E83","x"]"#.utf8)"##) == nil)
            #expect(CommentReader.commentPart(of: ##"let p = #"a\"// E83"# // T46 after"##) == "// T46 after")
            #expect(CommentReader.commentPart(of: ###"let q = ##"x"# // E83 still inside"## // R1"###) == "// R1")
            #expect(CommentReader.commentPart(of: "cancel { _ in /* T46 */ }") == " T46 ")
            let multiline = "let s = \"\"\"\n    // E83 is string content\n    \"\"\" // T46 behind the close\n// X21 after the string"
            #expect(CommentReader.comments(in: multiline).map(\.line) == [3, 4])
            #expect(CommentReader.comments(in: multiline).flatMap { CommentReader.letterShorthands(in: $0.text) } == ["T46", "X21"])
        }

        @Test("letter shorthands are found in every form, names of the outside world are none")
        func theLetterShorthands() {
            #expect(CommentReader.letterShorthands(in: "/// TF-9, GT-11, F5b-4, A27-3, E83") == ["TF-9", "GT-11", "F5b-4", "A27-3", "E83"])
            #expect(CommentReader.letterShorthands(in: "/// draws only what changed (K-TAB-100), see K-START-HANGS and K-W4902")
                    == ["K-TAB-100", "K-START-HANGS", "K-W4902"])
            #expect(CommentReader.letterShorthands(in: "/// #51/W1 and Teil 3/Y4a") == ["W1", "Y4a"], "a slash hides nothing")
            #expect(CommentReader.letterShorthands(in: "/// it stays (46-1), (128-44) is a catalog code, 30-41 s a range") == ["46-1"])
            #expect(CommentReader.letterShorthands(in: "// the hybrid of X25519 and ML-KEM-768, OK-ish").isEmpty)
            #expect(CommentReader.letterShorthands(in: "// SPDX GPL-3, UTF-8, SWR3, AX3, FNV-1a, `audio/*`").isEmpty)
            #expect(CommentReader.letterShorthands(in: CommentReader.withoutCodeSpans("// a lone ` T46 is prose")) == ["T46"])
            #expect(CommentReader.planSteps(in: "/// Welle 3b: the full grid") == ["3b"])
            #expect(CommentReader.planSteps(in: "/// waits 30s, a 64k buffer, an FNV-1a hash").isEmpty)
        }

        @Test("an older pass is found in every form, a word that begins alike is none")
        func theHistoryShorthands() {
            #expect(CommentReader.historyShorthands(in: "/// X²·1: the CC capsule") == ["X²·1"])
            #expect(CommentReader.historyShorthands(in: "// Teil 3: play frequency") == ["Teil 3"])
            #expect(CommentReader.historyShorthands(in: "// Weg B keeps it") == ["Weg B"])
            #expect(CommentReader.historyShorthands(in: "// measured in GT 3.2 and GT-8") == ["GT 3.2", "GT-8"])
            #expect(CommentReader.historyShorthands(in: "// the slider (decided) stays") == ["(decided)"])
            #expect(CommentReader.historyShorthands(in: "/// Gate 2: one router, behind the gate") == ["Gate 2"])
            #expect(CommentReader.historyShorthands(in: "// a part of the way back, Wegweiser, Teilnehmer").isEmpty)
        }

        @Test("German prose is found beside a quote, a quoted title and English are not")
        func theGermanWords() {
            #expect(CommentReader.germanWords(in: "// tragbar, weil eine fehlende Datei kein Fehler ist") == ["weil", "eine", "kein", "ist"])
            #expect(CommentReader.germanWords(in: "// „Krieg und Frieden\" bleibt stehen") == ["bleibt"])
            #expect(CommentReader.germanWords(in: "/// Explizite Insets (Root ignoriert Safe Areas)") == ["Explizite", "ignoriert"])
            #expect(CommentReader.germanWords(in: "// MARK: - Helfer") == ["Helfer"])
            #expect(CommentReader.germanWords(in: "// the row („Krieg und Frieden\") and \"Wir sind der Westen\"").isEmpty)
            #expect(CommentReader.germanWords(in: "// bearable, because a missing file is no error").isEmpty)
            #expect(CommentReader.carriesProseDash("/// one thought \u{2014} and a second one"))
            #expect(!CommentReader.carriesProseDash("/// the deck shows \"Artist \u{2014} Title\""))
            #expect(!CommentReader.carriesProseDash("/// one thought. And a second one"))
        }
    }
}
