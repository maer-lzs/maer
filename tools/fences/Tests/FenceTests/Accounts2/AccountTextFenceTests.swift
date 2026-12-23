// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The sentences a person reads when an access fails: each stands in
    /// every language of the app, and the German one says what is meant.
    @Suite struct AccountSentenceFenceTests {
        private static let catalog = "Sources/Localizable.xcstrings"
        private static let languages: Set = ["de", "es", "fr", "it"]

        /// A sentence, its German words where they are fixed, and what every
        /// language must keep of it.
        struct Sentence {
            let key: String
            var german: String?
            var keeps: String?
        }

        static let sentences = [
            Sentence(key: "Mär may not reach devices on your local network. Allow it in Settings under Mär, Local Network.",
                     german: "Mär darf keine Geräte im lokalen Netzwerk erreichen. Erlaube es in den Einstellungen unter Mär, Lokales Netzwerk."),
            Sentence(key: "This address cannot be read. Enter it like https://music.example.org.",
                     german: "Diese Adresse lässt sich nicht lesen. Gib sie so ein: https://music.example.org.",
                     keeps: "https://music.example.org"),
            Sentence(key: "This server gave an access that expires without a way to renew it. Please use an API key."),
            Sentence(key: "Your server was updated. Please sign in once more; your downloads and listening progress stay."),
            Sentence(key: "The sign-in could not be stored in the keychain."),
            Sentence(key: "Not saved yet."),
        ]

        /// What the catalog lacks of the sentences.
        static func lacks(_ file: TreeFile) throws -> [String] {
            let values = try StringCatalog.values(of: file)
            return sentences.flatMap { sentence -> [String] in
                let own = values.filter { $0.key == sentence.key && !$0.text.isEmpty }
                var lacks = languages.subtracting(own.map(\.language)).sorted().map { "\($0) lacks: \(sentence.key)" }
                if let german = sentence.german, own.first(where: { $0.language == "de" })?.text != german {
                    lacks.append("other German words: \(sentence.key)")
                }
                if let kept = sentence.keeps {
                    lacks += own.filter { !$0.text.contains(kept) }.map { "\($0.language) lost \(kept)" }
                }
                return lacks
            }
        }

        @Test("every sentence of a failed access stands in every language")
        func everySentenceInEveryLanguage() throws {
            let file = try Tree.shared.file(Self.catalog)
            // The catalog without a sentence, and one that lost its example.
            var offenders = Self.sentences.map { file.replacing("\"\($0.key)\"", with: "\"Another sentence, \($0.key.count)\"") }
            offenders.append(file.replacing("Gib sie so ein: https://music.example.org.", with: "Gib sie anders ein."))
            try Fence.eachFile([file], offenders: offenders) { try Self.lacks($0) }
        }

        @Test("sentences the app no longer says left the catalog")
        func theOldSentencesAreGone() throws {
            let old = ["That does not look like a server address.", "This server signs in only with tokens that expire"]
            try Fence.eachFile([try Tree.shared.file(Self.catalog)], offenders: old.map {
                TreeFile(path: Self.catalog, text: "{\"strings\": {\"\($0)\": {}}}")
            }) { file in try StringCatalog.keys(of: file).filter { key in old.contains { key.hasPrefix($0) } } }
        }
    }
}

extension TextGate {
    /// The rows of the inventory about the readiness of a source.
    @Suite struct SourceReadinessInventoryFenceTests {
        private static let inventory = "docs/components.md"
        private static let rule = "Sources/Models/SourceReadiness.swift"

        @Test("the inventory names every cause a source can lack")
        func theInventoryNamesEveryCause() throws {
            let files = try Tree.shared.files([Self.inventory, Self.rule])
            let planted = try files.at(Self.rule).replacing("    case servesNothing\n", with: "    case servesNothing\n    case plantedCause\n")
            try Fence.wholeSet(files, offenders: [planted, try files.at(Self.inventory).replacing("`.unreadableAddress`", with: "")]) { files in
                let causes = try files.at(Self.rule).code.matches(of: #/\n    case ([a-zA-Z]+)(?=\n)/#).map { String($0.output.1) }
                guard let row = try files.at(Self.inventory).lines.first(where: { $0.contains("Die Bereitschaft einer Quelle: `SourceReadiness`") }) else {
                    return ["no row for the readiness of a source"]
                }
                return causes.isEmpty ? ["no cause was read"] : causes.filter { !row.contains("`.\($0)`") }
            }
        }

        @Test("the row of the radio rules says in German that the other platforms have no counterpart")
        func theRadioRowNamesTheCounterpart() throws {
            let file = try Tree.shared.file(Self.inventory)
            let words = "Android und Desktop: Sammelpunkt, ohne Gegenstueck bisher"
            Fence.eachFile([file], offenders: [file.replacing(words, with: "Android and desktop: collection point")]) { file in
                guard let row = file.lines.first(where: { $0.hasPrefix("| `RadioMapping` · `ICYMetadata`") }) else { return ["no row"] }
                return row.contains(words) && !row.contains("collection point") ? [] : ["the row lost its words"]
            }
        }
    }
}
