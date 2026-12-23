// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What the string catalogs say, in every language the project knows.
    @Suite struct CatalogTextFenceTests {
        static let app = "Sources/Localizable.xcstrings"

        /// A catalog of one key with plain texts, as an offender.
        private static func catalog(_ key: String, _ texts: [String: String], at path: String = app) throws -> TreeFile {
            let units = texts.mapValues { ["stringUnit": ["value": $0]] }
            let json = try JSONSerialization.data(withJSONObject: ["strings": [key: ["localizations": units]]])
            return TreeFile(path: path, text: String(decoding: json, as: UTF8.self))
        }

        @Test("the project knows English, German, Spanish, French and Italian")
        func theProjectKnowsTheLanguages() throws {
            let project = try Tree.shared.file("Maer.xcodeproj/project.pbxproj")
            Fence.eachFile([project], offenders: [TreeFile(path: project.path, text: "knownRegions = (\n en,\n de,\n Base,\n);")]) { file in
                let block = file.text.firstMatch(of: #/knownRegions = \(([^)]*)\);/#)?.output.1 ?? ""
                let regions = block.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
                return regions == ["en", "de", "Base", "es", "fr", "it"] ? [] : ["knownRegions: \(regions)"]
            }
        }

        /// The texts with a counted number that a language says in one form
        /// for every count, measured. A text that gains its forms leaves the
        /// stock, a new one without forms grows it.
        static let countsWithOneForm = 55

        @Test("a count of episodes or tracks has its plural forms in English and every translation; the other counts with one form are a measured stock")
        func countsCarryTheirForms() throws {
            let file = try Tree.shared.file(Self.app)
            let offenders = [
                file.replacing("\"%lld episodes\" : {", with: "\"%lld other episodes\" : {"),
                try Self.catalog("%lld a", ["de": "%lld A"]),
            ]
            try Fence.eachFile([file], offenders: offenders) { file in
                let values = try StringCatalog.values(of: file).filter { $0.key.contains("%lld") }
                var found: [String] = []
                for language in ["de", "es", "fr", "it"] {
                    let mine = values.filter { $0.language == language }
                    let oneForm = Set(mine.filter(\.part.isEmpty).map(\.key)).subtracting(mine.filter { !$0.part.isEmpty }.map(\.key))
                    if let drift = StockDrift.total(oneForm.count, stock: Self.countsWithOneForm) { found.append("\(language): \(drift)") }
                    for key in ["%lld episodes", "%lld tracks"] where oneForm.contains(key) || !mine.contains(where: { $0.key == key }) {
                        found.append("\(language) says every count of \(key) in one form")
                    }
                }
                for key in ["%lld episodes", "%lld tracks"] {
                    let forms = Set(values.filter { $0.key == key && $0.language == "en" }.map(\.part))
                    if !forms.isSuperset(of: ["one", "other"]) { found.append("English says 1 of \(key)") }
                }
                return found
            }
        }

        /// The placeholders of a text by kind, position numbers left out: the
        /// rule the import of translations refuses a cell by.
        static func placeholders(_ text: String) -> [String] {
            guard text.contains("%") || text.contains("${") else { return [] }
            return text.matches(of: #/%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?(?:ll|l|h|q|z|t|j)?[@dDuUxXoOfeEgGcCsSaAp]|\$\{\w+\}/#)
                .map { String($0.output).replacing(#/^%\d+\$/#, with: "%") }
                .sorted()
        }

        @Test("every text carries the placeholders of its English text, and every Siri phrase the app's name")
        func everyLanguageKeepsThePlaceholders() throws {
            let offenders = [try Self.catalog("%@ episodes", ["de": "Folgen"]),
                             try Self.catalog("Play in ${applicationName}", ["de": "Abspielen"], at: "Sources/AppShortcuts.xcstrings")]
            try Fence.eachFile(try Tree.shared.files(StringCatalog.paths), offenders: offenders) { file in
                let values = try StringCatalog.values(of: file)
                let english = Dictionary(values.filter { $0.language == "en" }.map { ("\($0.key)#\($0.part)", $0.text) }) { first, _ in first }
                return values.filter { value in
                    guard value.language != "en" else { return false }
                    if file.name == "AppShortcuts.xcstrings" { return !value.text.contains("${applicationName}") }
                    return Self.placeholders(value.text) != Self.placeholders(english["\(value.key)#\(value.part)"] ?? value.key)
                }.map { "\($0.language) \($0.key)#\($0.part): \($0.text)" }
            }
        }

        @Test("placeholders compare by kind: a position does not count, a missing one does")
        func thePlaceholders() {
            #expect(Self.placeholders("%1$@ of %2$lld") == Self.placeholders("%lld von %@"))
            #expect(Self.placeholders("%@ episodes") != Self.placeholders("Folgen"))
            #expect(Self.placeholders("Play ${book} in ${applicationName}") == ["${applicationName}", "${book}"])
        }

        /// "Free" as a claim about the open catalogs, in every language.
        static let freeClaims = [
            "free catalog", "free music (jamendo)", "public-domain readings", "free labels",
            "freie kataloge", "freien katalog", "freie musik", "gemeinfreie lesungen", "freie labels",
            "catálogo libre", "catálogos libres", "música libre", "catálogo gratuito",
            "catalogue libre", "catalogues libres", "musique libre", "catalogue gratuit",
            "catalogo libero", "cataloghi liberi", "musica libera", "catalogo gratuito",
        ]

        @Test("no text says free about the open catalogs, in no language")
        func freeIsNoClaim() throws {
            let offenders = [try Self.catalog("From the Free Catalogs", [:]), try Self.catalog("Catalogs", ["de": "Freie Kataloge"])]
            try Fence.eachFile([try Tree.shared.file(Self.app)], offenders: offenders) { file in
                func claims(_ text: String) -> Bool { Self.freeClaims.contains(where: text.lowercased().contains) }
                return try StringCatalog.keys(of: file).filter(claims)
                    + StringCatalog.values(of: file).filter { claims($0.text) }.map { "\($0.language): \($0.key)" }
            }
        }

        @Test("the date of the last update stands in every language, in German as chosen")
        func theLastUpdateIsTranslated() throws {
            let key = "Last updated on %@."
            let untranslated = try Self.catalog(key, ["de": "Zuletzt aktualisiert am %@.", "es": key, "fr": "x %@.", "it": "x %@."])
            try Fence.eachFile([try Tree.shared.file(Self.app)], offenders: [untranslated]) { file in
                let values = try StringCatalog.values(of: file).filter { $0.key == key && $0.part.isEmpty }
                let texts = Dictionary(values.map { ($0.language, $0.text) }) { first, _ in first }
                return (texts["de"] == "Zuletzt aktualisiert am %@." ? [] : ["de: \(texts["de"] ?? "missing")"])
                    + ["es", "fr", "it"].filter { (texts[$0] ?? key) == key }.map { "\($0): not translated" }
            }
        }

        @Test("a count of chapters has its plural forms in every language")
        func chaptersAreCounted() throws {
            let one = try Self.catalog("%lld chapters", ["de": "%lld Kapitel"])
            try Fence.eachFile([try Tree.shared.file(Self.app)], offenders: [one]) { file in
                let values = try StringCatalog.values(of: file).filter { $0.key == "%lld chapters" }
                let others = ["en": "%lld chapters", "de": "%lld Kapitel", "es": "%lld capítulos", "fr": "%lld chapitres", "it": "%lld capitoli"]
                return others.sorted { $0.key < $1.key }.flatMap { language, text -> [String] in
                    let mine = values.filter { $0.language == language }
                    return (mine.contains { $0.part == "other" && $0.text == text } ? [] : ["\(language): no form for several"])
                        + (mine.contains { $0.part == "one" } ? [] : ["\(language): no form for one"])
                }
            }
        }
    }
}
