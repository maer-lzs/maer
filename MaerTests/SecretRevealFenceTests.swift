// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A ratchet on the places where a secret comes out: `.reveal()` stands
/// only in the files of the stock, each with its count and reason. The
/// stock only falls: a slice per service moves the value closer to its
/// door (a header, a query, a derivation) and lowers it.
///
/// The limit: the fence counts the call by its text, outside comments. A
/// value taken out another way (reflection, an unsafe cast) passes it.
struct SecretRevealFenceTests {
    /// The calls of `.reveal()` on the lines of a text, outside comments.
    nonisolated static func reveals(in text: String) -> Int {
        text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { sum, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("//"), !trimmed.hasPrefix("///") else { return sum }
            return sum + trimmed.components(separatedBy: ".reveal()").count - 1
        }
    }

    /// The files that take a secret out, with the count and the reason.
    nonisolated static let stock: [String: (count: Int, reason: String)] = [:]

    @Test("Ratchet: a secret comes out only where the stock names it", .needsTheSources)
    func revealsStayInTheStock() throws {
        var counts: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let found = Self.reveals(in: try SourceTree.text(file))
            if found > 0 { counts[file.lastPathComponent, default: 0] += found }
        }
        let drift = StockDrift.findings(counts: counts, stock: Self.stock.mapValues(\.count))
        #expect(drift.isEmpty, "a secret comes out beside the stock, or a stock above the count: \(drift)")
    }

    @Test("the fence counts each reveal and lets the definition and a comment pass")
    func theFenceIsCalibrated() {
        #expect(Self.reveals(in: "request.setValue(token.reveal(), forHTTPHeaderField: \"Authorization\")") == 1)
        #expect(Self.reveals(in: "let pair = (user.reveal(), password.reveal())") == 2)
        #expect(Self.reveals(in: "    func reveal() -> String { value }") == 0)
        #expect(Self.reveals(in: "    // token.reveal() goes into the header") == 0)
    }
}
#endif
