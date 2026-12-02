// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// No secret is written into the app: in `Sources`, `Secret(` never takes
/// a string literal. The literal syntax lives only in the test target
/// (`SecretLiteral.swift`); `init(_:)` is internal and would take a
/// literal too, past both ratchets. The stock is empty and stays so.
///
/// The limit: the fence reads one call per line by its text, outside
/// comments. A literal bound to a name first and then wrapped passes it.
struct SecretLiteralFenceTests {
    /// The calls of `Secret(` with a string literal on the lines of a text.
    nonisolated static func literals(in text: String) -> Int {
        let pattern = #/\bSecret\(\s*#*"/#
        return text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { sum, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("//") else { return sum }
            return sum + trimmed.matches(of: pattern).count
        }
    }

    /// Files allowed to wrap a literal, with the count and the reason. The
    /// one entry holds only while its file lies wholly inside `#if DEBUG`
    /// (`theSeedStaysOutOfRelease` below): a Release build has no such line.
    nonisolated static let stock: [String: (count: Int, reason: String)] = [
        "UITestSeed.swift": (1, "the fixed token of the UI test seed, no secret; the file is compiled only in Debug (`#if DEBUG` over the whole file)"),
    ]

    @Test("the seed's literal stays out of Release: UITestSeed.swift lies wholly inside #if DEBUG", .needsTheSources)
    func theSeedStaysOutOfRelease() throws {
        let file = try #require(ProjectFileIntegrityTests.sourceFiles().first { $0.lastPathComponent == "UITestSeed.swift" })
        let code = try SourceTree.text(file).split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("//") }
        #expect(code.first == "#if DEBUG", "the first line of code is \(code.first ?? "none")")
        #expect(code.last == "#endif", "the last line of code is \(code.last ?? "none")")
        #expect(code.filter { $0.hasPrefix("#if") }.count == code.filter { $0.hasPrefix("#endif") }.count,
                "the conditions do not close in pairs")
    }

    @Test("No secret literal in the app: Secret( never takes a string literal in Sources", .needsTheSources)
    func noLiteralBecomesASecret() throws {
        var counts: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let found = Self.literals(in: try SourceTree.text(file))
            if found > 0 { counts[file.lastPathComponent, default: 0] += found }
        }
        let drift = StockDrift.findings(counts: counts, stock: Self.stock.mapValues(\.count))
        #expect(drift.isEmpty, "a literal becomes a secret in the app: \(drift)")
    }

    @Test("the fence finds a literal and lets a value, a comment and the literal init pass")
    func theFenceIsCalibrated() {
        #expect(Self.literals(in: "let s = Secret(\"x\")") == 1)
        #expect(Self.literals(in: "let s = Secret( #\"x\"# )") == 1)
        #expect(Self.literals(in: "f(Secret(\"a\"), Secret(\"b\"))") == 2)
        #expect(Self.literals(in: "let s = Secret(value)") == 0)
        #expect(Self.literals(in: "let s = Secret(keys.proofBase64)") == 0)
        #expect(Self.literals(in: "    // Secret(\"x\") would be a literal") == 0)
        #expect(Self.literals(in: "let n = NotSecret(\"x\")") == 0)
    }
}
#endif
