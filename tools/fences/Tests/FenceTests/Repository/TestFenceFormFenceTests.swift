// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The fences keep their form, among the tests of the app and in the
    /// packages: a stock carries its reasons and locks both ways, and a case
    /// of the app's tests that reads the tree says so.
    @Suite struct TestFenceFormFenceTests {
        private static func planted(_ text: String) -> TreeFile { TreeFile(path: "MaerTests/XTests.swift", text: text) }

        // MARK: Stocks

        // Joined at run time, so no reader of stocks takes this file for one
        // of them.
        static let marker = "STOCK WITHOUT SINGLE " + "REASONS:"
        static let formerMarker = "BESTAND" + " OHNE EINZELGRUENDE"
        private static let declaration = "static " + "let"

        /// The declarations that map file names to a number, with whether the
        /// comment above says that one sentence covers every entry. A list of
        /// paths, a map to a reason and a single name are none.
        static func fileStocks(_ file: TreeFile) -> [(line: Int, head: String, excused: Bool)] {
            guard file.text.contains("static let") else { return [] }
            let lines = file.lines.map { $0.trimmingCharacters(in: .whitespaces) }
            var out: [(line: Int, head: String, excused: Bool)] = []
            var index = 0
            while index < lines.count {
                let head = lines[index]
                guard !head.hasPrefix("//"), head.contains(declaration), head.contains("[String"), head.contains("Int") else {
                    index += 1
                    continue
                }
                // The declaration ends where its bracket closes.
                var end = index
                while end < lines.count - 1, !lines[end].hasSuffix("]"), !(end > index && lines[end].hasPrefix("]")) { end += 1 }
                let names = Set(lines[index...end].flatMap { CodeReader.matches(#"[\p{L}\p{N}.+]+\.swift(?![\p{L}\p{N}.+])"#, in: $0) })
                let above = lines[..<index].reversed().prefix { $0.hasPrefix("//") || $0.isEmpty }
                if names.count >= 2 { out.append((line: index + 1, head: head, excused: above.contains { $0.contains(marker) })) }
                index = end + 1
            }
            return out
        }

        @Test("a stock of files carries its reason in each entry, or says that one covers all")
        func everyFileStockCarriesItsReasons() throws {
            func stock(_ name: String, _ above: String = "") -> String {
                above + "static " + "let \(name): [String: Int] = [\n    \"Foo.swift\": 1,\n    \"Bar.swift\": 2,\n]\n"
            }
            func rule(_ file: TreeFile) -> [String] {
                Self.fileStocks(file).filter { !$0.excused && !$0.head.contains("reason:") }.map { "line \($0.line): no reasons" }
                    + (file.text.contains(Self.formerMarker) ? ["the former marker"] : [])
            }
            let excused = stock("a", "// \(Self.marker) an inventory\n")
            try Fence.eachFile(TestCode.files(), offenders: [
                Self.planted(stock("a")), Self.planted(excused + stock("b")), Self.planted("// \(Self.formerMarker): x"),
            ], rule: rule)
            #expect(rule(Self.planted(excused)).isEmpty)
            #expect(Self.fileStocks(Self.planted(excused + stock("b"))).map(\.excused) == [true, false], "the marker frees its own stock alone")
            #expect(Self.fileStocks(Self.planted("let a = try source(\"Sources/Foo.swift\")\nlet b = try source(\"Sources/Bar.swift\")")).isEmpty)
            #expect(Self.fileStocks(Self.planted("static " + "let home: [String: Int] = [\"Foo.swift\": 1]")).isEmpty)
        }

        /// The stocks of numbers a file declares: a count per name on a type,
        /// a count with its reason anywhere, or one number named a stock.
        /// Texts between triple quotes are fixtures.
        static func numericStocks(_ file: TreeFile) -> [String] {
            let forms = [#"^[A-Za-z@()]*?staticlet(\w+):\[String:Int\]"#, #"^[A-Za-z@()]*?let(\w+):\[String:\(count:Int,reason:String\)\]"#,
                         #"^[A-Za-z@()]*?staticlet(\w+)=\["[^"]+":[0-9]"#, #"^[A-Za-z@()]*?staticlet(\w*[Ss]tock\w*)(?::Int)?=[0-9]"#]
            var names: [String] = []
            var inFixture = false
            for line in file.lines {
                if !inFixture, line.contains("let"), line.contains("[") || line.contains("tock") {
                    let bare = CodeReader.withoutWhitespace(line)
                    if let name = forms.lazy.compactMap({ CodeReader.groups($0, in: bare).first?[1] }).first { names.append(name) }
                }
                if line.contains("\"\"\""), CodeReader.occurrences(of: "\"\"\"", in: line) % 2 == 1 { inFixture.toggle() }
            }
            return names
        }

        /// The functions of a file that hand something to `StockDrift`, as
        /// calls: a stock given to one of them is compared there.
        static func driftHelpers(_ file: TreeFile) -> [String] {
            file.code.components(separatedBy: "func ").dropFirst().filter { $0.contains("StockDrift.") }
                .map { String($0.prefix { $0.isLetter || $0.isNumber || $0 == "_" }) + "(" }
        }

        /// The stocks that neither reach `StockDrift` nor are compared for
        /// equality: such a stock locks one way at most.
        static func oneWayStocks(_ file: TreeFile) -> [String] {
            let stocks = numericStocks(file)
            guard !stocks.isEmpty else { return [] }
            let readsTheDrift = ["StockDrift.findings(", "StockDrift.total(", "Fence.stock("].contains(where: file.code.contains)
            let helpers = driftHelpers(file)
            let lines = file.codeLines.map { CodeReader.withoutWhitespace($0) }
            return stocks.filter { name in
                let byDrift = ["StockDrift.", "Fence.stock(", "stock:Self.\(name)", "stock:\(name)", "keyed:Self.\(name)"]
                    + helpers.flatMap { ["\($0)Self.\(name)", "\($0)\(name)"] }
                let byEquality = ["==Self.\(name)", "==\(name)", "Self.\(name)==", "Self.\(name).mapValues(\\.count)=="]
                return !lines.contains { line in
                    guard line.contains(name) else { return false }
                    return (readsTheDrift && byDrift.contains(where: line.contains)) || byEquality.contains(where: line.contains)
                }
            }
        }

        @Test("a stock of numbers locks in both directions")
        func everyStockLocksBothWays() throws {
            let head = "nonisolated static " + "let fooStock: [String: Int] = [\"A.swift\": 2]"
            let oneWay = [
                head + "\nif count > (Self.fooStock[name] ?? 0) { bad() }",
                "static " + "let barStock:[String:Int]=[\"A.swift\":2]",
                "fileprivate " + "let held: [String: (count: Int, reason: String)] = [:]",
                "nonisolated fileprivate static " + "let probeStock = 4", "@MainActor public static " + "let otherStock = 4", "private(set) static " + "let thirdStock = 4",
                // A helper that compares nothing, beside a stock that is compared.
                head + "\nlet d = StockDrift.total(1, stock: 2)\nfunc held(_ s: [String: Int]) { show(s) }\nheld(Self.fooStock)",
            ]
            try Fence.eachFile(TestCode.files(), offenders: oneWay.map(Self.planted), rule: Self.oneWayStocks)
            for passes in [
                head + "\nlet d = StockDrift.findings(counts: c, stock: Self.fooStock)",
                head + "\nfunc held(_ s: [String: Int]) { check(StockDrift.findings(counts: c, stock: s)) }\nheld(Self.fooStock)",
                "static " + "let marks:[String:(count:Int,reason:String)]=[:]\n#expect(found==Self.marks.mapValues(\\.count))",
                "nonisolated static " + "let sumStock=5\nlet d = StockDrift.total(n, stock:Self.sumStock)",
                "let t = \"\"\"\n    static " + "let stock: [String: Int] = [\"X.swift\": 1]\n    \"\"\"",
            ] {
                #expect(Self.oneWayStocks(Self.planted(passes)).isEmpty, "\(passes)")
            }
        }

        // MARK: Reading the tree

        static let reads = ["SourceTree.root", "SourceTree.text(", "SourceTree.files(", "squeezedSource(", "sourceFiles(", "sourceTexts(",
                            "Self.source(", "StringCatalogOrderTests.entries(", "CatalogValues.all("]

        /// Cases that walk a folder of their own, not the tree.
        static let ownFolders: Set<String> = ["SourceTreeProbe.swift aWalkOverNothingSaysSo", "SourceTreeProbe.swift aWalkOverFilesFindsEach"]

        private static func withoutStrings(_ code: some StringProtocol) -> String {
            let text = String(code)
            guard text.contains("\"") else { return text }
            return CodeReader.expression(#""(?:[^"\\\n]|\\.)*""#)
                .stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "\"\"")
        }

        /// The functions of a file that read the tree themselves, as calls. A
        /// helper of a helper is not followed.
        static func readingHelpers(_ file: TreeFile) -> [String] {
            guard reads.contains(where: file.text.contains) else { return [] }
            let lines = file.lines
            return lines.indices.compactMap { index in
                guard lines[index].contains("func "),
                      let head = CodeReader.groups(#"^([ \t]*)(?:(?:@\w+|private|fileprivate|nonisolated|static|internal)\s+)*func ([A-Za-z_][A-Za-z0-9_]*)\((.*)$"#, in: lines[index]).first,
                      !lines[max(0, index - 3)..<index].contains(where: { $0.contains("@Test") }) else { return nil }
                let onOneLine = head[3].contains("{") && head[3].trimmingCharacters(in: .whitespaces).hasSuffix("}")
                let body = onOneLine ? String(head[3].drop { $0 != "{" }) : lines[(index + 1)...].prefix { $0 != head[1] + "}" }.joined(separator: "\n")
                let code = withoutStrings(body)
                return reads.contains(where: code.contains) ? head[2] + "(" : nil
            }
        }

        static func typeNames(_ file: TreeFile) -> [String] {
            CodeReader.groups(#"(?m)^(?:@\w+\s+)*(?:nonisolated\s+)?(?:struct|enum|final class|class|extension)\s+([A-Za-z0-9_]+)"#, in: file.text).map { $0[1] }
        }

        /// The cases that read the tree without a trait, by name. Only a mark
        /// at the start of a line opens a case. `helpers` are the reading
        /// functions of this file, `qualified` those of the others behind the
        /// name of their type.
        static func casesWithoutTheTrait(_ file: TreeFile, helpers: [String], qualified: Set<String>) -> [String] {
            let text = file.text
            let marks = CodeReader.expression(#"(?m)^[ \t]*@Test\("#).matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
            return marks.indices.compactMap { place in
                let part = text[marks[place].upperBound..<(place + 1 < marks.count ? marks[place + 1].lowerBound : text.endIndex)]
                guard let head = part.range(of: "func "), !part[..<head.lowerBound].contains(".needsThe"),
                      let open = part.range(of: "{", range: head.upperBound..<part.endIndex) else { return nil }
                let rest = part[open.upperBound...]
                let end = rest.range(of: "\n    }\n")?.lowerBound ?? rest.endIndex
                let code = withoutStrings(rest[..<end])
                // A bare name or one behind `Self.`, never a member of something else.
                let called = CodeReader.groups(#"(?:([A-Za-z0-9_]+)\.|(?<![A-Za-z0-9_.]))([A-Za-z0-9_]+\()"#, in: code)
                let readsIt = reads.contains(where: code.contains) || called.contains { call in
                    ((call[1].isEmpty || call[1] == "Self") && helpers.contains(call[2])) || qualified.contains(call[1] + "." + call[2])
                }
                return readsIt ? String(part[head.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" }) : nil
            }
        }

        static func bareReaders(_ files: [TreeFile]) -> Set<String> {
            let helpers = files.map(readingHelpers)
            var qualified: Set<String> = []
            for (file, own) in zip(files, helpers) where !own.isEmpty {
                for type in typeNames(file) { qualified.formUnion(own.map { "\(type).\($0)" }) }
            }
            return Set(zip(files, helpers).flatMap { file, own in casesWithoutTheTrait(file, helpers: own, qualified: qualified).map { "\(file.name) \($0)" } })
        }

        /// On a copy without the sources such a case fails instead of being
        /// left out with its reason.
        @Test("a case of the app's tests that reads the tree says so with a trait")
        func everyCaseCarriesTheTrait() throws {
            func test(_ traits: String, _ body: String) -> String { "    @Test(\"a\"\(traits))\n    func reads() throws {\n        \(body)\n    }\n" }
            let helper = "struct XTests {\n    static func own() throws -> String {\n        try SourceTree.text(url)\n    }\n\n"
            let files = try Tree.shared.files(in: ["MaerTests"])
            Fence.wholeSet(files, offenders: [
                test("", "_ = try Self.source(\"x\")"), test("", "_ = try SourceTree.text(url)"), helper + test("", "_ = try Self.own()"),
            ].map(Self.planted)) { files in
                Self.bareReaders(files).symmetricDifference(Self.ownFolders).sorted()
            }
            for passes in [test(",\n          .needsTheSources", "_ = try SourceTree.text(url)"), test("", "#expect(1 == 1)"), helper + test(", .needsTheSources", "_ = try Self.own()"),
                           test("", "let s = \"SourceTree.root\""), helper + test("", "_ = try Other.own()")] {
                #expect(Self.bareReaders([Self.planted(passes)]).isEmpty, "\(passes)")
            }
            let elsewhere = TreeFile(path: "MaerTests/YTests.swift", text: test("", "_ = try XTests.own()"))
            #expect(Self.bareReaders([Self.planted(helper), elsewhere]) == ["YTests.swift reads"])
        }
    }
}
