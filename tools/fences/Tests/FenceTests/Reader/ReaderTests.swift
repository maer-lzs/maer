// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

/// The reader and the holder of the fences, on trees of their own.
@Suite struct ReaderTests {
    /// A tree in a folder of its own, gone when the case ends.
    private func withTree(_ files: [String: String], _ body: (Tree, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tree-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        try body(Tree(root: root), root)
    }

    @Test("the walk finds files in subfolders and leaves build products out")
    func theWalk() throws {
        try withTree(["Sources/a.swift": "a", "Sources/inner/b.swift": "b", "Sources/c.md": "c",
                      "tools/x/.build/d.swift": "d"]) { (tree, _) throws in
            #expect(tree.paths == ["Sources/a.swift", "Sources/c.md", "Sources/inner/b.swift"])
            #expect(try tree.sources().map(\.name) == ["a.swift", "b.swift"])
            #expect(try tree.files(in: ["Source"]).isEmpty, "a folder is matched whole, not by its beginning")
        }
    }

    @Test("a file is read once, and one that is missing or no text throws")
    func theRead() throws {
        try withTree(["a.md": "one"]) { tree, root in
            #expect(try tree.file("a.md").text == "one")
            try Data("two".utf8).write(to: root.appendingPathComponent("a.md"))
            #expect(try tree.file("a.md").text == "one", "the second read went to the disk")
            #expect(throws: TreeError.self) { try tree.file("missing.md") }
            try Data([0xFF, 0xFE, 0x00]).write(to: root.appendingPathComponent("b.md"))
            #expect(throws: TreeError.self) { try tree.file("b.md") }
        }
    }

    @Test("the forms of a text: lines keep empty ones, code drops comment lines, squeezed drops line breaks")
    func theForms() {
        let file = TreeFile(path: "Sources/A.swift", text: "let a = 1\n    // let b = 2\n\nfoo(\n    bar)")
        #expect(file.name == "A.swift")
        #expect(file.lines.count == 5 && file.lines[2] == "")
        #expect(file.code == "let a = 1\n\nfoo(\n    bar)")
        #expect(file.squeezed == "let a = 1 foo( bar)")
        #expect(file.replacing("bar", with: "baz").squeezed == "let a = 1 foo( baz)")
    }

    @Test("a stock locks in both directions: growth, padding and an entry at zero are findings, the count itself is none")
    func theStock() {
        let stock = ["A.swift": 2, "B.swift": 1]
        #expect(StockDrift.findings(counts: ["A.swift": 2, "B.swift": 1], stock: stock).isEmpty)
        #expect(StockDrift.findings(counts: ["A.swift": 3, "B.swift": 1], stock: stock) == ["A.swift: 3 > 2, grown"])
        #expect(StockDrift.findings(counts: ["A.swift": 2], stock: stock) == ["B.swift: 0 < 1, padding"])
        #expect(StockDrift.findings(counts: ["C.swift": 1], stock: [:]) == ["C.swift: 1 > 0, grown"])
        #expect(StockDrift.findings(counts: [:], stock: ["Z.swift": 0]) == ["Z.swift: an entry at 0"])
        #expect(StockDrift.total(5, stock: 5) == nil)
        #expect(StockDrift.total(6, stock: 5) == "6 > 5, grown")
        #expect(StockDrift.total(4, stock: 5) == "4 < 5, padding")
    }

    @Test("the catalog reader finds plain texts, plural forms, substitutions and phrases")
    func theCatalog() throws {
        let file = TreeFile(path: "x.xcstrings", text: """
        {"strings": {"Key": {"localizations": {
          "de": {"stringUnit": {"value": "plain"}},
          "es": {"variations": {"plural": {"one": {"stringUnit": {"value": "single"}}}}},
          "fr": {"substitutions": {"n": {"variations": {"plural": {"other": {"stringUnit": {"value": "many"}}}}}}},
          "it": {"stringSet": {"values": ["phrase"]}}}}}}
        """)
        #expect(try StringCatalog.keys(of: file) == ["Key"])
        #expect(try StringCatalog.values(of: file).map { "\($0.language) \($0.part) \($0.text)" }
                == ["de  plain", "es one single", "fr n.other many", "it 1 phrase"])
        #expect(throws: (any Error).self) { try StringCatalog.values(of: TreeFile(path: "x.xcstrings", text: "{}")) }
    }

    private static let clean = TreeFile(path: "a.md", text: "fine")
    private static let broken = TreeFile(path: "b.md", text: "bad")
    private static func rule(_ file: TreeFile) -> [String] { file.text.contains("bad") ? ["bad"] : [] }

    @Test("a fence over kept files with an offender that breaks the rule is green")
    func aFenceHolds() {
        Fence.eachFile([Self.clean], offenders: [Self.broken], rule: Self.rule)
        Fence.wholeSet([Self.clean], offenders: [Self.broken]) { $0.flatMap(Self.rule) }
    }

    @Test("a fence is red over nothing, over a finding, without an offender and with an offender that passes")
    func aFenceTears() {
        withKnownIssue { Fence.eachFile([], offenders: [Self.broken], rule: Self.rule) }
        withKnownIssue { Fence.eachFile([Self.broken], offenders: [Self.broken], rule: Self.rule) }
        withKnownIssue { Fence.eachFile([Self.clean], offenders: [], rule: Self.rule) }
        withKnownIssue { Fence.eachFile([Self.clean], offenders: [Self.clean], rule: Self.rule) }
        withKnownIssue { Fence.wholeSet([], offenders: [Self.broken]) { $0.flatMap(Self.rule) } }
        withKnownIssue { Fence.wholeSet([Self.broken], offenders: [Self.broken]) { $0.flatMap(Self.rule) } }
        withKnownIssue { Fence.wholeSet([Self.clean], offenders: []) { $0.flatMap(Self.rule) } }
        withKnownIssue { Fence.wholeSet([Self.clean], offenders: [Self.clean]) { $0.flatMap(Self.rule) } }
    }

    @Test("the two forms without comments and the dense one: a comment behind code goes, an address stays, the lines keep their number")
    func theFormsWithoutComments() {
        let file = TreeFile(path: "a.swift", text: "let u = \"https://x\" // why\n// all\nfoo(a,\n    b)")
        #expect(file.uncommented == "let u = \"https://x\" \n\nfoo(a,\n    b)")
        #expect(file.dense == "letu=\"https://x\"//whyfoo(a,b)")
        #expect(file.count(of: "foo(") == 1 && file.count(of: "all") == 0)
    }

    @Test("a pattern gives its matches with their groups, an unused group empty")
    func thePattern() {
        // A match that lacks a part of the pattern is still found: the plain
        // search before the expression asks only for what every match holds.
        for (pattern, text) in [("door?s", "doos"), ("(?i)token", "TOKEN"), ("token|name", "name"), ("tokens*", "token"), ("name(token)?", "name"),
                                ("[token]name", "ename"), ("token{0}name", "tokename"), (#"a\.name\(\w+"#, "a.name(x"), ("(?m)^name$", "x\nname"),
                                ("(?!token)name", "name"), (#"\bname\b"#, "self.name")] {
            #expect(Pattern(pattern).isFound(in: text) && Pattern(pattern).count(in: text) == 1, "\(pattern) does not find \(text)")
        }
        let pattern = Pattern(#"(a)|(b)c"#)
        #expect(pattern.matches(in: "a bc") == [["a", "a", ""], ["bc", "", "b"]])
        #expect(pattern.count(in: "a bc a") == 3)
        #expect(pattern.places(in: "ä bc").map { [$0.start, $0.end] } == [[3, 5]], "a place is counted in bytes")
        #expect(pattern.isFound(in: "xbc") && !pattern.isFound(in: "b"))
    }

    @Test("the plain search answers like the library's: every place, none overlapping, a letter in either spelling")
    func thePlainSearch() {
        let text = "aXbXXc Mär Ma\u{308}r"
        for sought in ["X", "XX", "c", "q", "Mär", "Ma\u{308}r", "är", " "] {
            let wide = Substring(sought)
            #expect(text.contains(sought) == text.contains(wide), "\(sought)")
            #expect(text[...].contains(sought) == text.contains(wide), "\(sought) in a part")
            #expect(text.components(separatedBy: sought) == text.components(separatedBy: wide), "\(sought)")
            #expect(text.ranges(of: sought) == text.ranges(of: wide), "\(sought)")
        }
        #expect("XXX".components(separatedBy: "XX") == ["", "X"] && "".contains("") && !"".contains("X"))
    }

    @Test("a word begins behind the dot of its receiver")
    func aWordBehindItsReceiver() {
        let word = Pattern(#"\bapiClient\b"#)
        for text in ["self.apiClient", "session.apiClient.items()", "$0.apiClient", "apiClient"] { #expect(word.isFound(in: text), "\(text)") }
        for text in ["myapiClient", "_apiClient", "apiClients"] { #expect(!word.isFound(in: text), "\(text)") }
        Fence.eachFile([.planted("let x = 1")], offenders: [.planted("self.apiClient.items()")]) { word.isFound(in: $0.code) ? ["asks it"] : [] }
    }

    @Test("a stock is held in both directions, over files of one name together")
    func aStockIsHeld() {
        let files = [TreeFile(path: "a/x.md", text: "bad"), TreeFile(path: "b/x.md", text: "bad bad")]
        let more = TreeFile(path: "c/y.md", text: "bad")
        let sites = { (file: TreeFile) in file.count(of: "bad") }
        Fence.stock(files, ["x.md": 3], offenders: [more, TreeFile(path: "a/x.md", text: "")], sites: sites)
        withKnownIssue { Fence.stock(files, ["x.md": 2], offenders: [more], sites: sites) }
        withKnownIssue { Fence.stock(files, ["x.md": 4], offenders: [more], sites: sites) }
        withKnownIssue { Fence.stock(files, ["x.md": 3, "gone.md": 1], offenders: [more], sites: sites) }
    }

    @Test("a decision in one function: a fixed value or argument, an answer thrown away, a second maker and a lost home are red")
    func aDecisionIsHeld() throws {
        let home = TreeFile(path: "Sources/Models/R.swift", text: "enum R { static func known(_ x: Int?) -> Int? { x } }")
        let view = TreeFile(path: "Sources/Views/V.swift", text: "show(seconds: R.known(a))")
        let decision = OneDecision("R.known(", in: home.path, askedIn: [view.path: ["R.known(a)"]],
                                   beside: [(#"seconds: (?!R\.known\()"#, "show(seconds: 0)")])
        try Fence.decision(decision, in: [home, view])
        #expect(try decision.findings(in: [home, view.replacing("R.known(a)", with: "0")]).count == 2)
        // The call that stands is new, the one of the table is gone.
        #expect(try decision.findings(in: [home, view.replacing("R.known(a)", with: "R.known(0)")]).count == 2)
        #expect(try decision.findings(in: [home, TreeFile(path: view.path, text: "_ = R.known(a)")]).count == 2)
        #expect(try decision.findings(in: [home.replacing("known", with: "other"), view]).count == 1)
        #expect(try decision.findings(in: [home.replacing("known", with: "knownBefore"), view]).count == 1)
        #expect(throws: TreeError.self) { try decision.findings(in: [view]) }
        withKnownIssue { try Fence.decision(decision, in: [home, view, TreeFile(path: "Sources/Views/W.swift", text: "R.known(b)")]) }
        let blunt = OneDecision("R.known(", in: home.path, askedIn: [view.path: ["R.known(a)"]], beside: [("never", "a sample without the form")])
        withKnownIssue { try Fence.decision(blunt, in: [home, view]) }
    }

    @Test("a call is read whole, over lines, strings and brackets, and an answer thrown away is marked")
    func aCallIsReadWhole() {
        let known = OneDecision("R.known(", in: "R.swift", askedIn: [:])
        let calls = { (decision: OneDecision, text: String) in decision.calls(in: .planted(text)) }
        #expect(calls(known, "R.known(\n    a,\n    b(1)\n) + R.known(\")\")") == ["R.known( a, b(1) )", "R.known(\")\")"])
        #expect(calls(known, "R.known(R.known(a))") == ["R.known(R.known(a))", "R.known(a)"])
        #expect(calls(known, "// R.known(a)\nR.known(b") == ["R.known( does not close"])
        for before in ["_ = ", "_ = try? await ", "_ = self."] { #expect(calls(known, before + "R.known(a)") == ["_ = R.known(a)"], "\(before)") }
        #expect(calls(known, "let x = R.known(a)") == ["R.known(a)"])
        let label = OneDecision(".lock(feedURL:", in: "R.swift", askedIn: [:])
        #expect(calls(label, "x(subs.lock(feedURL: a)); _ = subs.lock(feedURL: b)") == [".lock(feedURL: a)", "_ = .lock(feedURL: b)"])
    }
}

extension SourceFences {
    /// The fence over the fences: whoever reads the shared tree holds the
    /// rule through `Fence`, or the case could pass over nothing.
    @Suite struct EveryFenceIsHeldTests {
        /// The cases of a test file that read the tree without `Fence`. A case
        /// runs from its mark to the next one, helpers behind it included.
        static func looseCases(in file: TreeFile) -> [String] {
            let shared = "Tree." + "shared"
            let holders = ["Fence.eachFile(", "Fence.wholeSet(", "Fence.stock(", "Fence.decision("]
            return file.code.components(separatedBy: "\n").reduce(into: [[String]]()) { cases, line in
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("@Test(") { cases.append([]) }
                if !cases.isEmpty { cases[cases.count - 1].append(line) }
            }
            .map { $0.joined(separator: "\n") }
            .filter { text in text.contains(shared) && !holders.contains { text.contains($0) } }
            .map { "a case reads the tree without Fence: \($0.prefix(100))" }
        }

        @Test("every case that reads the shared tree holds its rule through Fence")
        func everyCaseIsHeld() throws {
            let loose = TreeFile(path: "x.swift", text: "    @Test(\"a\")\n    func a() throws {\n        _ = try Tree." + "shared.sources()\n    }\n")
            try Fence.eachFile(Tree.shared.files(in: ["tools/fences/Tests"]), offenders: [loose], rule: Self.looseCases)
        }
    }
}
