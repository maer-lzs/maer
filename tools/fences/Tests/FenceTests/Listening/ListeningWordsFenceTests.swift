// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The words of the listening state that were decided as sentences, and
    /// the texts of the Continue widget's settings.
    @Suite struct ListeningWordsFenceTests {
        static let decided = [
            "Add Chapter": "Kapitel hinzufügen",
            "No chapter follows from here.": "Ab hier folgt kein Kapitel mehr.",
            "Opens the question": "Öffnet die Frage",
        ]

        static let shared = "Sources/Models/WidgetShared.swift"

        /// The settings of the widget as it names them, each in German too;
        /// "Continue Listening" is the widget's own name.
        static let settings = ["Audiobooks", "Content", "Continue Listening", "First Source", "Last Heard", "Music",
                               "Podcasts", "Radio", "Second Source", "Source", "Two Sources"]

        static func german(_ file: TreeFile) throws -> [String: String] {
            Dictionary(try StringCatalog.values(of: file).filter { $0.language == "de" && $0.part.isEmpty }.map { ($0.key, $0.text) },
                       uniquingKeysWith: { first, _ in first })
        }

        /// The keys whose German is translated, not proposed or waiting.
        static func translated(_ file: TreeFile) throws -> Set<String> {
            let json = try JSONSerialization.jsonObject(with: Data(file.text.utf8)) as? [String: Any]
            let strings = json?["strings"] as? [String: Any] ?? [:]
            return Set(strings.filter { _, entry in
                let localizations = (entry as? [String: Any])?["localizations"] as? [String: Any]
                let unit = (localizations?["de"] as? [String: Any])?["stringUnit"] as? [String: Any]
                return unit?["state"] as? String == "translated"
            }.keys)
        }

        @Test("each setting is still one the widget names, and its German is translated")
        func theSettingsAreTheWidgets() throws {
            let catalog = try Tree.shared.file("Sources/Localizable.xcstrings"), named = try Tree.shared.file(Self.shared)
            try Fence.wholeSet([catalog, named], offenders: [
                named.replacing("\"Two Sources\"", with: "\"Both Sources\""),
                catalog.replacing("\"translated\"", with: "\"needs_review\""),
            ]) { files in
                let code = try files.at(Self.shared).squeezed, translated = try Self.translated(files.at(catalog.path))
                return Self.settings.filter { $0 != "Continue Listening" && !code.contains("\"\($0)\"") }.map { "the widget names no \($0)" }
                    + Self.settings.filter { !translated.contains($0) }.map { "the German of \($0) is not translated" }
            }
        }

        @Test("the decided words stand in the catalog, in German as decided, and the widget's settings have a German text")
        func theDecidedWords() throws {
            let catalog = try Tree.shared.file("Sources/Localizable.xcstrings")
            try Fence.eachFile([catalog], offenders: [
                catalog.replacing("Kapitel hinzufügen", with: "Kapitel dazu"),
                catalog.replacing("\"Opens the question\"", with: "\"Shows the question\""),
                catalog.replacing("\"Two Sources\"", with: "\"Both Sources\""),
            ]) { file in
                let german = try Self.german(file)
                return Self.decided.sorted { $0.key < $1.key }.compactMap { key, text in
                    german[key] == text ? nil : "\(key) says \(german[key] ?? "nothing")"
                } + Self.settings.filter { german[$0]?.isEmpty != false }.map { "\($0) has no German text" }
            }
        }

        @Test("the refusal of a chain without a next chapter stands in every language of the app")
        func everyLanguage() throws {
            let catalog = try Tree.shared.file("Sources/Localizable.xcstrings")
            let key = "No chapter follows from here."
            try Fence.eachFile([catalog], offenders: [catalog.replacing("\"\(key)\"", with: "\"No chapter\"")]) { file in
                let spoken = Set(try StringCatalog.values(of: file).filter { $0.key == key && !$0.text.isEmpty }.map(\.language))
                return Set(["de", "es", "fr", "it"]).subtracting(spoken).sorted().map { "\(key) is missing in \($0)" }
            }
        }
    }
}

extension TextGate {
    /// What the pages and the inventory say about the listening state.
    @Suite struct ListeningPagesFenceTests {
        struct Row: Sendable, CustomTestStringConvertible {
            let path: String
            /// How the one row begins or what marks it.
            let mark: String
            var says: [String] = []
            var never: [String] = []

            var testDescription: String { "\(path): \(mark)" }
        }

        static let rows: [Row] = [
            Row(path: "docs/features.md", mark: "Glass pill for playback",
                says: ["the pill of a lower position above the mini player, which opens the player with the question",
                       "in the full player, where the question stands, it opens the log too"]),
            Row(path: "docs/features.de.md", mark: "Glas-Pille für Wiedergabe",
                says: ["„Du warst schon weiter“", "öffnet den Player mit der Frage",
                       "der Pille eines niedrigeren Stands über der Mini-Leiste, die öffnet den Player mit der Frage",
                       "im vollen Player, wo die Frage steht, öffnet auch sie das Protokoll"]),
            Row(path: "docs/components.md", mark: "Die Frage nach dem niedrigeren Stand",
                says: ["Android und Desktop: betroffen", "A-CONFLICT-TEXT", "D-CONFLICT-TEXT",
                       "im grossen Player, wo die Frage steht, oeffnet auch sie das Protokoll"]),
            Row(path: "docs/components.md", mark: "| `BookFeaturedCard` |",
                says: ["`FeaturedChapter.title`", "`BookChapterSource`", "`PlayingChapterLine`"]),
            Row(path: "docs/components.md", mark: "| **`PerfSignpost`**", never: ["vor dem ersten Bild"]),
        ]

        static func findings(_ file: TreeFile, _ row: Row) -> [String] {
            guard let line = file.text.split(separator: "\n").first(where: { $0.contains(row.mark) }) else { return ["the row \(row.mark) is gone"] }
            return row.says.filter { !line.contains($0) }.map { "\(row.mark) does not say \($0)" }
                + row.never.filter { line.contains($0) }.map { "\(row.mark) says \($0)" }
        }

        @Test("the page and the inventory say what the app does", arguments: rows)
        func theRowSaysIt(_ row: Row) throws {
            let file = try Tree.shared.file(row.path)
            let offenders = row.says.map { file.replacing($0, with: "") }
                + row.never.map { file.replacing(row.mark, with: "\(row.mark) \($0)") }
            Fence.eachFile([file], offenders: offenders) { Self.findings($0, row) }
        }

        @Test("the German page no longer names the old notice of a conflict")
        func theOldNoticeIsGone() throws {
            let path = "docs/features.de.md"
            try Fence.eachFile([Tree.shared.file(path)], offenders: [TreeFile(path: path, text: "Konflikt erkannt")]) {
                $0.text.contains("Konflikt erkannt") ? ["names the old notice"] : []
            }
        }
    }
}
