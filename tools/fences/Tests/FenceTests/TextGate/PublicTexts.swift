// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import TreeReader

/// The texts a stranger reads, named once for every fence over them.
enum PublicTexts {
    static let readmes = ["README.md", "README.de.md"]

    /// The detail pages the readmes link, each in both languages.
    static let detailPages = ["privacy", "features", "sync-and-sign-in", "architecture", "endpoints"]
        .flatMap { ["docs/\($0).md", "docs/\($0).de.md"] }

    static let surface = readmes + detailPages

    /// Everything that is published or sent with the app.
    static let published = surface + [
        "CHANGELOG.md", "docs/EULA.md", "LICENSE-ADDITIONAL-TERMS", "docs/appstore.md", "site/l/index.html", "site/l/l.js",
    ]

    /// The text of one section, from its heading to the next one of its level.
    static func section(_ heading: String, in text: String) -> String? {
        guard let start = text.range(of: heading) else { return nil }
        let rest = text[start.upperBound...]
        return String(rest[..<(rest.range(of: "\n## ")?.lowerBound ?? rest.endIndex)])
    }

    /// One statement is a bullet with the lines that continue it: markdown
    /// wraps a sentence, and a claim must not escape at a line break.
    static func statements(in text: String) -> [String] {
        var out: [String] = [""]
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingPrefix(while: \.isWhitespace)
            if trimmed.isEmpty || trimmed.hasPrefix("- ") {
                out.append(String(line))
            } else {
                out[out.count - 1] += " " + String(line)
            }
        }
        return out
    }

    /// Whether a text carries an em or an en dash. Box characters are none.
    static func carriesDash(_ text: some StringProtocol) -> Bool {
        text.contains { $0 == "\u{2014}" || $0 == "\u{2013}" }
    }
}
