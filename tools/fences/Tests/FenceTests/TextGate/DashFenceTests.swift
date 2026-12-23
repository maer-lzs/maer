// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension TextGate {
    /// No em or en dash in a published text: a comma, a colon, a bracket or
    /// a full stop instead. Lines drawn with box characters are none.
    @Suite struct DashFenceTests {
        /// Lines that keep a dash because they are no prose, by file and
        /// whole line, so a changed line loses its exception.
        static let exceptions: [String: Set<String>] = [
            // The characters a shortened description drops at its end.
            "site/l/l.js": ["    return cut.replace(/[\\s.,;:!?\u{2026}\u{2013}\u{2014}-]+$/, \"\") + \"\u{2026}\";"],
        ]

        @Test("no published text carries a dash")
        func noPublishedTextCarriesADash() throws {
            let files = try Tree.shared.files(PublicTexts.published)
            let script = try files.at("site/l/l.js")
            let offenders = [files[0].appending("a \u{2014} b"), files[1].appending("a \u{2013} b"), script.replacing("return cut.replace", with: "")]
            Fence.eachFile(files, offenders: offenders) { file in
                let kept = Self.exceptions[file.path] ?? []
                var out = kept.subtracting(file.lines).map { "an exception names a line that is gone: \($0)" }
                for (index, line) in file.lines.enumerated() where PublicTexts.carriesDash(line) && !kept.contains(line) {
                    out.append("line \(index + 1)")
                }
                return out
            }
        }

        /// The dashes of the documents that are not published, in lines per
        /// file. The hook refuses a new one; this stock only falls.
        static let stock = ["app-keys.md": 4, "components.md": 327, "katalog-rechtelage.md": 10, "playlist-migration.md": 5]

        @Test("the dashes in the other documents only fall")
        func theOtherDashesOnlyFall() throws {
            let files = try Tree.shared.files(in: ["docs"], extensions: ["md"])
            let inventory = try files.at("docs/components.md")
            Fence.wholeSet(files, offenders: [inventory.appending("\na \u{2014} b"), TreeFile(path: "docs/components.md", text: "x")]) { files in
                var counts: [String: Int] = [:]
                for file in files { counts[file.name] = file.lines.filter { PublicTexts.carriesDash($0) }.count }
                return StockDrift.findings(counts: counts, stock: Self.stock)
            }
        }
    }
}
