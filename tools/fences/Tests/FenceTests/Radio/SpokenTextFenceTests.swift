// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension TextGate {
    /// What Siri hears of the app: the phrases with their German set, and
    /// the spoken names of the app. And the names of countries, which come
    /// from the system and are no texts of the catalog.
    @Suite struct SpokenTextFenceTests {
        private static let shortcuts = "Sources/AppShortcuts.swift"
        private static let phraseCatalog = "Sources/AppShortcuts.xcstrings"
        private static let catalog = "Sources/Localizable.xcstrings"
        private static let plist = "Maer-Info.plist"
        private static let nameCatalog = "Sources/InfoPlist.xcstrings"

        /// The phrases per shortcut, as the catalog spells them.
        static func phrases(in file: TreeFile) -> [[String]] {
            file.code.components(separatedBy: "phrases: [").dropFirst().map { tail in
                (tail.components(separatedBy: "]").first ?? "").components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { $0.hasPrefix("\"") }
                    .map { line in
                        (line.hasSuffix(",") ? String(line.dropLast()) : line).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                            .replacing("\\(.applicationName)", with: "${applicationName}")
                            .replacing(#/\\\(\\\.\$([a-z]+)\)/#) { "${\($0.output.1)}" }
                    }
            }
        }

        @Test("every shortcut has a phrase that names the app as an app, and none spells the name out")
        func everyShortcutNamesTheApp() throws {
            let file = try Tree.shared.file(Self.shortcuts)
            Fence.eachFile([file], offenders: [
                TreeFile(path: file.path, text: "phrases: [\n\"Play in \\(.applicationName)\",\n]\nphrases: [\n\"Play in the \\(.applicationName) app\",\n]"),
                TreeFile(path: file.path, text: "phrases: [\n\"Play in the Mär app\",\n]\nphrases: [\n\"Play in the \\(.applicationName) app\",\n]"),
                TreeFile(path: file.path, text: ""),
            ]) { file in
                let sets = Self.phrases(in: file)
                guard sets.count >= 2 else { return ["the phrases were not found"] }
                let word = #/(?i)\bapp\b/#.wordBoundaryKind(.simple)
                return sets.filter { set in !set.contains { $0.firstMatch(of: word) != nil } }
                    .map { "no phrase with the word app: \($0)" }
                    + sets.flatMap { $0 }.filter { $0.contains("Mär") || $0.localizedCaseInsensitiveContains("maer") }
                    .map { "a phrase spells the name out: \($0)" }
            }
        }

        /// The two ways a German speaker names an app: "von der App X" and
        /// "in der X-App". Siri matches the phrase as it is written.
        @Test("the phrases carry both spoken forms of the app", arguments: ["von der App ${applicationName}", "${applicationName}-App"])
        func bothSpokenFormsStand(_ form: String) throws {
            let file = try Tree.shared.file(Self.shortcuts)
            Fence.eachFile([file], offenders: [
                file.replacing("von der App \\(.applicationName)", with: "mit \\(.applicationName)").replacing("\\(.applicationName)-App", with: "\\(.applicationName)"),
            ]) { file in
                Self.phrases(in: file).contains { $0.contains { $0.contains(form) } } ? [] : ["no phrase with \(form)"]
            }
        }

        /// The build files a shortcut's phrases under its first one; a
        /// German device hears the German set of that key.
        @Test("the Siri catalog carries each shortcut under its first phrase, with every phrase in German")
        func theCatalogCarriesEveryPhrase() throws {
            let files = try Tree.shared.files([Self.shortcuts, Self.phraseCatalog])
            let lost = try files.at(Self.shortcuts)
            try Fence.wholeSet(files, offenders: [
                TreeFile(path: lost.path, text: lost.text.replacing("phrases: [\n", with: "phrases: [\n\"A phrase the catalog lacks\",\n")),
                files.at(Self.phraseCatalog).replacing("\"translated\"", with: "\"stale\""),
            ]) { files in
                let sets = Self.phrases(in: try files.at(Self.shortcuts))
                let file = try files.at(Self.phraseCatalog)
                let german = Dictionary(grouping: try StringCatalog.values(of: file).filter { $0.language == "de" }, by: \.key)
                var out: [String] = []
                if Set(try StringCatalog.keys(of: file)) != Set(sets.compactMap(\.first)) { out.append("the keys are not the first phrases") }
                for set in sets {
                    guard let key = set.first else { out.append("a shortcut without a phrase"); continue }
                    if Set(german[key, default: []].map(\.text)) != Set(set) { out.append("the German phrases of \(key) are not the shortcut's") }
                }
                if file.text.contains("\"stale\"") || !file.text.contains("\"translated\"") { out.append("a phrase is stale or not translated") }
                return out
            }
        }

        private static func entries(_ text: String) throws -> [String: Any] {
            try PropertyListSerialization.propertyList(from: Data(text.utf8), format: nil) as? [String: Any] ?? [:]
        }

        @Test("the plist names the spoken forms of the app, each with its sound, and the name the system speaks")
        func eachSpokenNameHasItsSound() throws {
            let file = try Tree.shared.file(Self.plist)
            try Fence.eachFile([file], offenders: [
                file.replacing("INAlternativeAppNamePronunciationHint", with: "Lost"),
                file.replacing("CFBundleSpokenName", with: "Lost"),
                file.replacing("Maer App", with: "Another"),
            ]) { file in
                let plist = try Self.entries(file.text)
                let spoken = plist["INAlternativeAppNames"] as? [[String: String]] ?? []
                let names = spoken.compactMap { $0["INAlternativeAppName"] }
                return ["Maer App", "Mär App"].filter { !names.contains($0) }.map { "\($0) is no spoken form" }
                    + spoken.filter { ($0["INAlternativeAppNamePronunciationHint"] ?? "").isEmpty }.map { "without its sound: \($0)" }
                    + ((plist["CFBundleSpokenName"] as? String ?? "").isEmpty ? ["no spoken name"] : [])
            }
        }

        /// The build sets the two names of the bundle from its settings.
        private static let setByTheBuild: Set<String> = ["CFBundleDisplayName", "CFBundleName"]

        /// The strings file replaces by the KEY of the plist: an entry named
        /// by a value replaces nothing and says so by not being translated.
        @Test("an entry of the plist's catalog is a key of the plist, or marked as not translated")
        func everyEntryReplacesSomething() throws {
            let files = try Tree.shared.files([Self.plist, Self.nameCatalog])
            try Fence.wholeSet(files, offenders: [
                files.at(Self.nameCatalog).replacing("\"CFBundleSpokenName\"", with: "\"A value of the plist\""),
                files.at(Self.nameCatalog).replacing("\"shouldTranslate\" : false", with: "\"shouldTranslate\" : true"),
            ]) { files in
                let plist = try Self.entries(try files.at(Self.plist).text)
                let file = try files.at(Self.nameCatalog)
                let json = try JSONSerialization.jsonObject(with: Data(file.text.utf8)) as? [String: Any]
                let strings = json?["strings"] as? [String: [String: Any]] ?? [:]
                let languages = Set(try StringCatalog.values(of: file).filter { $0.key == "CFBundleSpokenName" }.map(\.language))
                return strings.filter { name, entry in
                    plist[name] == nil && !Self.setByTheBuild.contains(name) && entry["shouldTranslate"] as? Bool != false
                }.map { "replaces nothing and counts as translatable: \($0.key)" }
                    + ["de", "en"].filter { !languages.contains($0) }.map { "the spoken name is missing in \($0)" }
            }
        }

        /// Three older names of the same things would leave two words for one.
        @Test("the switch of the station catalog and the list of own stations carry one name each, in German too")
        func theRadioCatalogHasOneName() throws {
            let file = try Tree.shared.file(Self.catalog)
            let german = ["Radio Catalog": "Radio-Katalog", "Your Own Stations": "Eigene Radiosender"]
            let gone: Set<String> = ["Show Radio tab", "Internet radio", "My Streams"]
            try Fence.eachFile([file], offenders: [
                TreeFile(path: file.path, text: "{\"strings\": {}}"), file.replacing("\"Radio-Katalog\"", with: "\"Radio Katalog\""),
                file.replacing("\"Your Own Stations\"", with: "\"My Streams\""),
            ]) { file in
                let values = try StringCatalog.values(of: file).filter { $0.language == "de" }
                return german.filter { key, text in !values.contains { $0.key == key && $0.text == text } }.map { "\($0.key) is not \($0.value)" }.sorted()
                    + (try StringCatalog.keys(of: file)).filter { gone.contains($0) }.map { "an older name stays: \($0)" }
            }
        }

        @Test("no country's name is a text of the catalog, nor the row's sentence with a preposition")
        func countriesAreNoTexts() throws {
            let file = try Tree.shared.file(Self.catalog)
            let english = Locale(identifier: "en")
            let countries = Set(["DE", "AT", "CH", "GB", "AU", "CA", "NZ", "FR", "BE", "IT", "ES", "NL", "SE", "NO", "DK", "FI",
                                 "PT", "JP", "KR"].compactMap { english.localizedString(forRegionCode: $0) } + ["Korea", "Popular in %@"])
            #expect(countries.count == 21, "the system names every country")
            try Fence.eachFile([file], offenders: ["Germany", "Popular in %@"].map {
                TreeFile(path: file.path, text: "{\"strings\": {\"\($0)\": {}}}")
            }) { file in
                try StringCatalog.keys(of: file).filter { countries.contains($0) }
            }
        }
    }
}
