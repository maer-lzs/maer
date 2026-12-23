// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// The words of the player that were decided as sentences: a change of
    /// the wording is a decision, not an edit.
    @Suite struct PlayerWordsFenceTests {
        /// The English text, which is the key, and its German one.
        static let decided: [String: String] = [
            "track unavailable": "Titel nicht verfügbar",
            "not reachable": "nicht erreichbar",
            "not loaded": "nicht geladen",
            "download unreadable": "Download nicht lesbar",
            "cannot play": "kann nicht wiedergeben",
            "Download unreadable, playing from the server": "Download nicht lesbar, läuft vom Server",
            "Download unreadable. Online it plays from the server.": "Download nicht lesbar. Mit Netz läuft er vom Server.",
            "Nothing to continue yet.": "Noch nichts zum Weiterhören.",
            "Nothing to resume: last played not found": "Das zuletzt Gehörte ist nicht mehr verfügbar.",
            "Nothing to resume: title not found": "Dieser Titel ist nicht mehr verfügbar.",
            "The last thing you played, one tap away.": "Das zuletzt Gehörte, mit einem Tippen.",
        ]

        /// The keys that are no text themselves, with their English one.
        static let english: [String: String] = [
            "Nothing to resume: last played not found": "The last thing you played is no longer available.",
            "Nothing to resume: title not found": "This title is no longer available.",
        ]

        /// Words that were replaced and stand in no catalog any more.
        static let gone = ["Lower progress?", "Overwrite", "Conflict detected"]

        @Test("the English text of a key that is no text itself, and no replaced words beside the new ones")
        func theEnglishWordsAndTheGoneOnes() throws {
            let catalog = try Tree.shared.file("Sources/Localizable.xcstrings")
            try Fence.eachFile([catalog], offenders: [
                catalog.replacing("This title is no longer available.", with: "Not found"),
                catalog.replacing("\"cannot play\" :", with: "\"Overwrite\" :"),
                catalog.replacing("\"cannot play\" :", with: "\"Nothing is overwritten without confirmation.\" :"),
            ]) { file in
                let values = try StringCatalog.values(of: file)
                let texts = Dictionary(values.filter { $0.language == "en" && $0.part.isEmpty }.map { ($0.key, $0.text) },
                                       uniquingKeysWith: { first, _ in first })
                let wrong = Self.english.sorted { $0.key < $1.key }.compactMap { key, text in
                    texts[key] == text ? nil : "\(key) says \(texts[key] ?? "nothing")"
                }
                let back = try StringCatalog.keys(of: file).filter { key in
                    Self.gone.contains(key) || key.contains("Nothing is overwritten without confirmation")
                }
                return wrong + back.map { "\($0) stands in the catalog again" }
            }
        }

        @Test("the decided words of the player stand in the catalog, in German as decided")
        func theDecidedWords() throws {
            let catalog = try Tree.shared.file("Sources/Localizable.xcstrings")
            let sentence = "Download nicht lesbar, läuft vom Server"
            try Fence.eachFile([catalog], offenders: [catalog.replacing(sentence, with: "Datei kaputt"),
                                                     catalog.replacing("\"cannot play\"", with: "\"can not play\"")]) { file in
                let german = Dictionary(try StringCatalog.values(of: file).filter { $0.language == "de" && $0.part.isEmpty }
                    .map { ($0.key, $0.text) }, uniquingKeysWith: { first, _ in first })
                return Self.decided.sorted { $0.key < $1.key }.compactMap { key, text in
                    german[key] == text ? nil : "\(key) says \(german[key] ?? "nothing")"
                }
            }
        }
    }
}
