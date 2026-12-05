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
    static func casesWithoutTheTrait(in text: String) -> [String] {
        var found: [String] = []
        for part in text.components(separatedBy: "@Test(").dropFirst() {
            guard let head = part.range(of: "func "),
                  let open = part.range(of: "{", range: head.upperBound..<part.endIndex) else { continue }
            let header = part[..<head.lowerBound]
            let name = part[head.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" }
            var body = part[open.upperBound...]
            if let end = body.range(of: "\n    }\n") { body = body[..<end.lowerBound] }
            if Self.reads.contains(where: { body.contains($0) }) && !header.contains(".needsThe") {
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

    @Test("every case of the test folder that reads the sources carries a needsThe trait", .needsTheTests)
    func everyCaseCarriesTheTrait() throws {
        var bare: [String] = []
        for file in SourceTree.files(under: SourceTree.root.appendingPathComponent("MaerTests"))
        where file.pathExtension == "swift" && file.lastPathComponent != "SourceTraitFenceTests.swift" {
            for name in Self.casesWithoutTheTrait(in: try SourceTree.text(file)) {
                bare.append("\(file.lastPathComponent) \(name)")
            }
        }
        let named = Set(bare)
        #expect(named.subtracting(Self.stock.keys).sorted() == [], "these read the tree without a trait")
        #expect(Set(Self.stock.keys).subtracting(named).sorted() == [], "the stock stands above the count")
    }
}
#endif
