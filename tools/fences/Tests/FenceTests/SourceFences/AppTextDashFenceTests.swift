// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The texts of the app carry no em or en dash either: every key and
    /// value of the catalogs, and every string literal that can reach the
    /// screen.
    @Suite struct AppTextDashFenceTests {
        @Test("no key and no value of a catalog carries a dash, in any language")
        func theCatalogs() throws {
            let files = try Tree.shared.files(StringCatalog.paths)
            let german = #"{"strings": {"K": {"localizations": {"de": {"stringUnit": {"value": "a \#u{2014} b"}}}}}}"#
            let key = #"{"strings": {"a \#u{2013} b": {}}}"#
            try Fence.eachFile(files, offenders: [german, key].map { TreeFile(path: "Sources/Localizable.xcstrings", text: $0) }) { file in
                let keys = try StringCatalog.keys(of: file).filter { PublicTexts.carriesDash($0) }
                let values = try StringCatalog.values(of: file).filter { PublicTexts.carriesDash($0.text) }
                return keys.map { "en: \($0.prefix(60))" } + values.map { "\($0.language): \($0.text.prefix(60))" }
            }
        }

        /// Files whose dashes are input or data, not prose the app shows.
        static let exceptions: [String: String] = [
            "PodcastWorkOrder.swift": "the title splitter accepts dashes as separators",
            "RadioModels.swift": "the splitter of the playing title does the same",
            "RadioLogoData.swift": "a generated table of file names",
            "HoerspielCuration.swift": "feed titles as the broadcaster spells them",
            "ProgressDiagnosis.swift": "the text of a diagnosis export",
            "RadioLogoReport.swift": "the text of a diagnosis export",
            "LibraryViewModel.swift": "one regular expression that strips a number at the end",
        ]

        /// What marks a line whose literals never reach the screen.
        static let exemptMarkers = ["Logger", "logger.", "os_log", "privacy:", ".regularExpression", "Text(verbatim:"]

        /// The literals of a line that carry a dash, a comment behind the
        /// code left out.
        static func literals(in line: String) -> [String] {
            guard PublicTexts.carriesDash(line), !line.trimmingCharacters(in: .whitespaces).hasPrefix("//"),
                  !exemptMarkers.contains(where: { line.contains($0) }) else { return [] }
            var literals: [String] = []
            var current: String?
            var previous: Character = " "
            for character in line {
                if character == "\"" && previous != "\\" {
                    if let literal = current { literals.append(literal); current = nil } else { current = "" }
                } else if current != nil {
                    current?.append(character)
                } else if character == "/" && previous == "/" {
                    break
                }
                previous = character
            }
            return literals.filter { PublicTexts.carriesDash($0) }
        }

        @Test("no literal of the sources that can reach the screen carries a dash")
        func theLiterals() throws {
            let files = try Tree.shared.sources().filter { Self.exceptions[$0.name] == nil }
            Fence.eachFile(files, offenders: [TreeFile(path: "Sources/X.swift", text: "Text(\"a \u{2014} b\")")]) { file in
                file.lines.enumerated().flatMap { number, line in Self.literals(in: line).map { "line \(number + 1): \($0.prefix(50))" } }
            }
        }

        @Test("the reader finds the literal of an app text and passes comments, logs and verbatim texts")
        func theReader() {
            let dash = "\u{2014}"
            #expect(Self.literals(in: "Text(\"Offline \(dash) last state\")") == ["Offline \(dash) last state"])
            #expect(Self.literals(in: "return String(localized: \"Name A\u{2013}Z\")") == ["Name A\u{2013}Z"])
            // A sentence that ends in "log." is app text all the same.
            #expect(Self.literals(in: "Text(\"Reload the catalog. Nothing \(dash) yet\")") == ["Reload the catalog. Nothing \(dash) yet"])
            #expect(Self.literals(in: "Text(\"Offline: last state\")").isEmpty)
            #expect(Self.literals(in: "// the text said \"Offline \(dash) last state\"").isEmpty)
            #expect(Self.literals(in: "let x = 1 // \"a \(dash) b\"").isEmpty)
            #expect(Self.literals(in: "Logger.app.info(\"COVER pot=memo \(dash) x\")").isEmpty)
            #expect(Self.literals(in: "Text(verbatim: \"a \(dash) b\")").isEmpty)
        }
    }
}
