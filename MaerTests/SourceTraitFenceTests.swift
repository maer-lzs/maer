// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A case that reads the source tree says so with a `needsThe…` trait;
/// without it, a copy without the sources fails instead of skipping. Read
/// over every file of the test folder. Measured on a copy whose sources,
/// documents and project file were taken away after the build: what this
/// reader names is what failed there.
struct SourceTraitFenceTests {
    /// The ways a case reads the tree: its root, a file of it, a walk, a
    /// squeezed source, a suite's own `source(` helper, and the catalogue
    /// readers of the other suites.
    static let reads = ["SourceTree.root", "SourceTree.text(", "SourceTree.files(", "squeezedSource(",
                        "sourceFiles(", "sourceTexts(", "Self.source(",
                        "StringCatalogOrderTests.entries(", "CatalogValues.all("]

    /// Cases the reader names that read no file of the tree, with why.
    static let stock: [String: String] = [
        "SourceTreeProbe.swift aWalkOverNothingSaysSo": "walks an empty folder of its own, not the tree",
        "SourceTreeProbe.swift aWalkOverFilesFindsEach": "walks a folder of its own, not the tree",
    ]

    /// The cases of a test file that read the sources without a trait, by
    /// function name. The header runs from `@Test(` to `func`, so a trait on
    /// a line of its own counts; the body ends where the function closes.
    /// Only a mark at the start of a line opens a case: `@Test(` inside a
    /// string is text. Reads are looked for in the code, strings taken out.
    /// `helpers` are the reading helpers of this file, by call (`name(`):
    /// called bare or through `Self.`, never as a member of something else,
    /// so a helper named `read(` does not stand for every `x.read(`.
    static func casesWithoutTheTrait(in text: String, reads: [String] = Self.reads, helpers: [String] = []) -> [String] {
        let calls = helpers.compactMap { call -> NSRegularExpression? in
            let name = call.dropLast()
            return try? NSRegularExpression(pattern: "(?<![A-Za-z0-9_.])\(name)\\(|Self\\.\(name)\\(")
        }
        func callsAHelper(_ code: String) -> Bool {
            calls.contains { $0.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)) != nil }
        }
        var found: [String] = []
        for part in text.split(separator: #/^[ \t]*@Test\(/#.anchorsMatchLineEndings(), omittingEmptySubsequences: false).dropFirst() {
            guard let head = part.range(of: "func "),
                  let open = part.range(of: "{", range: head.upperBound..<part.endIndex) else { continue }
            let header = part[..<head.lowerBound]
            let name = part[head.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" }
            var body = part[open.upperBound...]
            if let end = body.range(of: "\n    }\n") { body = body[..<end.lowerBound] }
            let code = Self.withoutStrings(body)
            if (reads.contains(where: { code.contains($0) }) || callsAHelper(code)) && !header.contains(".needsThe") {
                found.append(String(name))
            }
        }
        return found
    }

    @Test("the reader finds a case that reads the sources without a trait, and passes one with it")
    func theReaderReads() {
        let without = "@Test(\"a\")\n    func readsBare() throws {\n        _ = try Self.source(\"x\")\n    }\n"
        let with = "@Test(\"b\", .needsTheSources)\n    func readsWithTrait() throws {\n        _ = try Self.source(\"x\")\n    }\n"
        let pure = "@Test(\"c\")\n    func pure() {\n        #expect(1 == 1)\n    }\n"
        #expect(Self.casesWithoutTheTrait(in: without + with + pure) == ["readsBare"])
    }

    @Test("a trait on a line of its own and any needsThe trait count; a read through SourceTree.text is named")
    func theReaderSeesEveryForm() {
        let multiLine = "@Test(\"d\",\n          .needsTheSources)\n    func readsWithTraitBelow() throws {\n        _ = try SourceTree.text(url)\n    }\n"
        let site = "@Test(\"e\", .needsTheSite)\n    func readsTheSite() throws {\n        _ = SourceTree.root\n    }\n"
        let text = "@Test(\"f\")\n    func readsByText() throws {\n        _ = try SourceTree.text(url)\n    }\n"
        let after = "@Test(\"g\")\n    func pureBeforeAHelper() {\n        #expect(1 == 1)\n    }\n\n    static func helper() throws -> String { try SourceTree.text(url) }\n"
        #expect(Self.casesWithoutTheTrait(in: multiLine + site + text + after) == ["readsByText"])
    }

    /// The helpers of the test files that read the tree themselves, as
    /// calls (`name(`): a case that calls one reads the tree too. A helper
    /// is a `func` at the start of a line that is not a case; its body runs
    /// to the brace at its own indent, or to the end of its line when it
    /// closes there. One step: a helper of a helper is not followed.
    static func readingHelpers(in texts: [String]) -> [String] {
        var found: [String] = []
        for text in texts {
            let lines = text.components(separatedBy: "\n")
            for (index, line) in lines.enumerated() {
                guard let match = line.firstMatch(of: #/^([ \t]*)(?:(?:@\w+|private|fileprivate|nonisolated|static|internal)\s+)*func ([A-Za-z_][A-Za-z0-9_]*)\(/#) else { continue }
                if lines[max(0, index - 3)..<index].contains(where: { $0.contains("@Test") }) { continue }
                let indent = String(match.1)
                let rest = line[match.range.upperBound...]
                var body = ""
                if let open = rest.firstIndex(of: "{"), rest.trimmingCharacters(in: .whitespaces).hasSuffix("}") {
                    body = String(rest[rest.index(after: open)...])
                } else {
                    for next in lines.dropFirst(index + 1) {
                        if next == indent + "}" { break }
                        body += next + "\n"
                    }
                }
                let code = Self.withoutStrings(Substring(body))
                let call = String(match.2) + "("
                if Self.reads.contains(where: { code.contains($0) }), !found.contains(call) { found.append(call) }
            }
        }
        return found
    }

    /// The names of the types a test file declares or extends, for the calls
    /// of its helpers from other files (`FetchAnswerTests.squeezedSource(`).
    static func typeNames(in text: String) -> [String] {
        text.matches(of: #/^(?:@\w+\s+)*(?:nonisolated\s+)?(?:struct|enum|final class|class|extension)\s+([A-Za-z0-9_]+)/#.anchorsMatchLineEndings())
            .map { String($0.1) }
    }

    /// Code with its one-line string literals emptied.
    static func withoutStrings(_ code: Substring) -> String {
        String(code).replacing(#/"(?:[^"\\\n]|\\.)*"/#, with: "\"\"")
    }

    @Test("an @Test( inside a string makes no case, and a read named only inside a string is none")
    func aLiteralIsNoCase() {
        let literal = "@Test(\"h\")\n    func pureWithALiteral() {\n        let s = \"@Test(\\\"x\\\")\\n    func fake() { _ = SourceTree.root }\"\n        #expect(!s.isEmpty)\n    }\n"
        #expect(Self.casesWithoutTheTrait(in: literal) == [])
    }

    @Test("a helper of a test file that reads the tree is a reader, and a case calling it without a trait is named")
    func aHelperIsAReader() {
        let text = "    static func ownReader() throws -> String {\n        try SourceTree.text(url)\n    }\n\n    @Test(\"i\")\n    func callsTheHelper() throws {\n        _ = try Self.ownReader()\n    }\n\n    @Test(\"j\", .needsTheSources)\n    func callsItWithTrait() throws {\n        _ = try Self.ownReader()\n    }\n"
        let helpers = Self.readingHelpers(in: [text])
        #expect(helpers == ["ownReader("])
        #expect(Self.casesWithoutTheTrait(in: text, reads: Self.reads + helpers) == ["callsTheHelper"])
    }

    @Test("every case of the test folder that reads the sources carries a needsThe trait", .needsTheTests)
    func everyCaseCarriesTheTrait() throws {
        var bare: [String] = []
        let files = SourceTree.files(under: SourceTree.root.appendingPathComponent("MaerTests"))
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != "SourceTraitFenceTests.swift" }
        let texts = try files.map { try SourceTree.text($0) }
        // A helper reads inside its own file by its bare call; from another
        // file only through the name of its type.
        let own = texts.map { Self.readingHelpers(in: [$0]) }
        var reads = Self.reads
        for (text, helpers) in zip(texts, own) {
            for type in Self.typeNames(in: text) { reads += helpers.map { "\(type).\($0)" } }
        }
        for ((file, text), helpers) in zip(zip(files, texts), own) {
            for name in Self.casesWithoutTheTrait(in: text, reads: reads, helpers: helpers) {
                bare.append("\(file.lastPathComponent) \(name)")
            }
        }
        let named = Set(bare)
        #expect(named.subtracting(Self.stock.keys).sorted() == [], "these read the tree without a trait")
        #expect(Set(Self.stock.keys).subtracting(named).sorted() == [], "the stock stands above the count")
    }
}
#endif
