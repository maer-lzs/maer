// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A case that reads the source tree says so with `.needsTheSources`;
/// without it, a copy without the sources fails instead of skipping. Read
/// for the suites named here; the whole suite is not counted yet.
struct SourceTraitFenceTests {
    static let suites = ["SubsonicKeyMoveTests.swift", "CardCornerInsetTests.swift", "FeaturedChapterTests.swift"]

    /// The cases of a test file that read the sources without the trait,
    /// by function name. A case reads the sources when its body names the
    /// tree's root, a squeezed source or a suite's own `source(` helper.
    static func casesWithoutTheTrait(in text: String) -> [String] {
        let reads = ["SourceTree.root", "squeezedSource(", "Self.source("]
        var found: [String] = []
        for part in text.components(separatedBy: "@Test(").dropFirst() {
            guard let head = part.range(of: "func "),
                  let open = part.range(of: "{", range: head.upperBound..<part.endIndex) else { continue }
            let header = part[..<head.lowerBound]
            let name = part[head.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" }
            let body = part[open.upperBound...]
            if reads.contains(where: { body.contains($0) }) && !header.contains("needsTheSources") {
                found.append(String(name))
            }
        }
        return found
    }

    @Test("the reader finds a case that reads the sources without the trait, and passes one with it")
    func theReaderReads() {
        let without = "@Test(\"a\")\n    func readsBare() throws {\n        _ = try Self.source(\"x\")\n    }\n"
        let with = "@Test(\"b\", .needsTheSources)\n    func readsWithTrait() throws {\n        _ = try Self.source(\"x\")\n    }\n"
        let pure = "@Test(\"c\")\n    func pure() {\n        #expect(1 == 1)\n    }\n"
        #expect(Self.casesWithoutTheTrait(in: without + with + pure) == ["readsBare"])
    }

    @Test("every source-reading case of the named suites carries needsTheSources", .needsTheTests)
    func theNamedSuitesCarryTheTrait() throws {
        for suite in Self.suites {
            let text = try String(contentsOf: SourceTree.root.appendingPathComponent("MaerTests/\(suite)"), encoding: .utf8)
            #expect(Self.casesWithoutTheTrait(in: text) == [], "\(suite)")
        }
    }
}
#endif
