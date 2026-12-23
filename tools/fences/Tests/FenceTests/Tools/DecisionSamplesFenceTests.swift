// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The note of a decision is read the same in the sources and by the commit
    /// hook. The hook reads its shapes out of the one list `decisionPatterns`;
    /// this fence reads the same list the same way and holds it to the samples
    /// both share (`scripts/hooks/decision-samples.txt`). The words beside the
    /// shapes are the hook's own business.
    @Suite struct DecisionSamplesFenceTests {
        private static let list = Pattern(#"(?s)static let decisionPatterns = \[(.*?)\n\s*\]"#)
        private static let shape = Pattern(##"#"(.*?)"#"##)

        /// The files that hold the list, wherever they lie among the tests: a
        /// copy beside the first is held to the same samples.
        private static func holders() throws -> [TreeFile] {
            let head = "static let decision" + "Patterns = ["
            return try Tree.shared.files(in: ["MaerTests", "tools/fences/Tests"]).filter { $0.code.contains(head) }
        }

        /// The German stem the samples name beside the shapes.
        private static let stem = "entscheid"

        static func disagreements(samples: String, shapes: [Pattern]) -> [String] {
            let read = samples.split(separator: "\n").filter { !$0.hasPrefix("#") }.map { $0.split(separator: " ", maxSplits: 1).map(String.init) }
            guard read.count >= 10, !shapes.isEmpty else { return ["\(read.count) samples and \(shapes.count) shapes were read"] }
            return read.compactMap { sample in
                guard sample.count == 2, ["hit", "miss"].contains(sample[0]) else { return "no sample: \(sample)" }
                let found = shapes.contains { $0.isFound(in: sample[1]) } || sample[1].lowercased().contains(stem)
                return found == (sample[0] == "hit") ? nil : "\(sample[0]): \(sample[1])"
            }
        }

        @Test("the shapes find the note in every sample marked hit and in none marked miss")
        func theSamples() throws {
            let samples = try Tree.shared.file("scripts/hooks/decision-samples.txt")
            let holders = try Self.holders()
            #expect(!holders.isEmpty, "the list of the shapes was not found")
            for holder in holders {
                let list = Self.list.matches(in: holder.text).first?[1] ?? ""
                let shapes = Self.shape.matches(in: list).map { Pattern($0[1]) }
                Fence.eachFile([samples], offenders: [
                    samples.appending("\nhit nothing of the kind"), samples.appending("\nmiss decided on 2026-12-02"),
                    samples.appending("\nmaybe a word that is none"), .planted("hit decided on 2026-12-02", at: samples.path),
                ]) { Self.disagreements(samples: $0.text, shapes: shapes) }
                // The known price of finding "2.12.": a section of that shape
                // behind the word reads as a date, one of 3.5. does not.
                #expect(shapes.contains { $0.isFound(in: "the decision, see 3.10. for the rows") }, "\(holder.path)")
                #expect(!shapes.contains { $0.isFound(in: "the decision, see 3.5. for the rows") }, "\(holder.path)")
            }
        }
    }
}
