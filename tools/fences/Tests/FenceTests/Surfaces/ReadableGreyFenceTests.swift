// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The palest grey of the system stands on symbols beside a text, such as
    /// the arrow at the end of a row, never on words or numbers: against a
    /// cell it measures 1.7 to 1 (light) and 2.5 to 1 (dark).
    @Suite struct ReadableGreyFenceTests {
        private static let pale = Pattern(#"\.foregroundStyle\(\.tertiary\)"#)
        /// A symbol with its modifiers up to the grey.
        private static let paleSymbol = Pattern(
            #"Image\(systemName: (?:[^()]|\([^()]*\))*\)(?: ?\.(?!foregroundStyle)\w+\((?:[^()]|\([^()]*\))*\))* ?\.foregroundStyle\(\.tertiary\)"#)

        static func paleWords(in file: TreeFile) -> [String] {
            guard file.code.contains(".tertiary)") else { return [] }
            let words = pale.count(in: file.squeezed) - paleSymbol.count(in: file.squeezed)
            return words > 0 ? ["\(words) texts in the palest grey"] : []
        }

        @Test("no word and no number stands in the palest grey")
        func wordsAreReadable() throws {
            try Fence.eachFile(Tree.shared.files(in: ["Sources", "LiveActivityWidget"]), offenders: [
                .planted("Text(verbatim: line)\n    .font(.caption2).foregroundStyle(.tertiary)"),
                .planted("Label(\"x\", systemImage: \"y\").foregroundStyle(.tertiary)"),
                .planted("Image(systemName: \"a\").foregroundStyle(.tertiary)\nText(\"b\").foregroundStyle(.tertiary)"),
            ], rule: Self.paleWords)
            #expect(Self.paleWords(in: .planted("Image(systemName: \"chevron.right\")\n    .font(.system(size: 3))\n    .foregroundStyle(.tertiary)")).isEmpty)
        }
    }
}
