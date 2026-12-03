// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The note of a decision is read the same in the sources and in the commit
/// hook: both read `scripts/hooks/decision-samples.txt`, and the hook reads
/// its shapes from `decisionPatterns`. A day of one digit is a date too.
struct DecisionSamplesTests {
    @Test("the fence of the sources finds the note in every sample marked hit and in none marked miss", .needsTheSources)
    func theSamples() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("scripts/hooks/decision-samples.txt"))
        var read = 0
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, ["hit", "miss"].contains(parts[0]) else { continue }
            read += 1
            let found = !ProjectFileIntegrityTests.decisionWords(in: parts[1]).isEmpty
            #expect(found == (parts[0] == "hit"), "\(parts[0]): \(parts[1])")
        }
        #expect(read >= 10, "the samples were not read: \(read)")
    }
}
#endif
