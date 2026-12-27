// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Inside the label of a `Menu` the style `.primary` is the first level
    /// of the tint around it, not the text colour: a button beside it stands
    /// in white, the menu in orange. A label says `Color.primary`.
    @Suite struct MenuLabelFenceTests {
        /// The end of the block whose opening brace stands at `open`.
        private static func end(of open: String.Index, in code: String) -> String.Index {
            var depth = 0
            var at = open
            while at < code.endIndex {
                if code[at] == "{" { depth += 1 }
                if code[at] == "}" { depth -= 1; if depth == 0 { return at } }
                at = code.index(after: at)
            }
            return at
        }

        /// The labels of the menus of a file.
        static func labels(_ file: TreeFile) -> [Substring] {
            let code = file.squeezed
            return code.ranges(of: "Menu { ").compactMap { start in
                if start.lowerBound > code.startIndex, code[code.index(before: start.lowerBound)].isLetter { return nil }
                let open = code.index(start.upperBound, offsetBy: -2)
                let rest = code[end(of: open, in: code)...]
                guard rest.hasPrefix("} label: {") else { return nil }
                let label = code.index(rest.startIndex, offsetBy: 9)
                return code[label..<end(of: label, in: code)]
            }
        }

        @Test("no label of a menu takes the tint by the style primary")
        func noLabelTakesTheTint() throws {
            let files = try Tree.shared.sources()
            #expect(files.flatMap(Self.labels).count > 5, "the labels are no longer found")
            let offenders = [".foregroundStyle(.primary)", ".foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))"].map {
                TreeFile(path: "Sources/Views/X.swift", text: "Menu {\n    Button(\"A\") { a() }\n} label: {\n    Image(systemName: \"a\")\n        \($0)\n}")
            }
            Fence.eachFile(files, offenders: offenders) { file in
                Self.labels(file).filter { $0.contains("Style(.primary)") }.map { _ in "a label wears the tint as .primary" }
            }
        }
    }
}
