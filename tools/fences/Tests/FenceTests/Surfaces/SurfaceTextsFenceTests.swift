// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension TextGate {
    /// The catalog's durations, the rows of the inventory that name a
    /// surface's measure, and the guide for home and away.
    @Suite struct SurfaceTextsFenceTests {
        static let catalog = "Sources/Localizable.xcstrings"

        @Test("a German duration stands in one form, with a period behind each unit, and the second English form is gone")
        func theCatalogCarriesOneForm() throws {
            let file = try Tree.shared.file(Self.catalog)
            let short = #"{"strings": {"K": {"localizations": {"de": {"stringUnit": {"value": "%lld Std %lld Min."}}}}}}"#
            let back = #"{"strings": {"%lld h %lld min": {}}}"#
            try Fence.eachFile([file], offenders: [short, back].map { TreeFile(path: Self.catalog, text: $0) }) { file in
                let second = try StringCatalog.keys(of: file).filter { $0 == "%lld h %lld min" }
                let german = try StringCatalog.values(of: file).filter { value in
                    value.language == "de" && value.text.range(of: #"%lld min\b|\bStd(?!\.)\b"#, options: .regularExpression) != nil
                }
                return second.map { "the second form \($0)" } + german.map { "\($0.key): \($0.text)" }
            }
        }

        /// The word for what the keychain holds, one per language in both
        /// sentences, and the word for an audiobook, which is no book of a file.
        static let refusals = ["The sign-in could not be stored in the keychain.", "The sign-in could not be removed from the keychain."]
        static let access = ["de": "Zugangsdaten", "es": "datos de acceso", "fr": "identifiants", "it": "credenziali"]
        static let missingChapters = "Not every chapter of this book could be downloaded. Nothing was imported."

        @Test("both sentences of a keychain that refused name the sign-in with one word, and a book is called a book")
        func oneWordForOneThing() throws {
            let file = try Tree.shared.file(Self.catalog)
            func text(_ key: String, _ language: String, _ value: String) -> TreeFile {
                TreeFile(path: Self.catalog, text: "{\"strings\": {\"\(key)\": {\"localizations\": {\"\(language)\": {\"stringUnit\": {\"value\": \"\(value)\"}}}}}}")
            }
            try Fence.eachFile([file], offenders: [
                text(Self.refusals[1], "de", "Die Anmeldung konnte nicht aus dem Schlüsselbund entfernt werden."),
                text(Self.missingChapters, "fr", "Les chapitres de ce livre audio."), text(Self.missingChapters, "it", "Questo audiolibro."),
            ]) { file in
                try StringCatalog.values(of: file).compactMap { value in
                    if Self.refusals.contains(value.key), let word = Self.access[value.language], !value.text.localizedCaseInsensitiveContains(word) {
                        return "\(value.language) names the sign-in by another word than \(word): \(value.text)"
                    }
                    let audio = value.text.localizedCaseInsensitiveContains("audio") || value.text.contains("Hörbuch")
                    return value.key == Self.missingChapters && audio ? "\(value.language) calls the book an audiobook" : nil
                }
            }
        }

        /// The first cell of an inventory row, and the measures it names.
        static let rows: [(start: String, names: [String])] = [
            ("| `CardDownloadBadge` · `CardMarks`", ["`CardMetrics.cornerInset`", "`CardMarks.edgePadding`"]),
            ("| `AdaptiveGlassBackground`", ["`GlassScrim`"]),
        ]

        @Test("the inventory's row of a surface names the measure it takes")
        func theInventoryNamesTheMeasures() throws {
            let inventory = try Tree.shared.file("docs/components.md")
            Fence.eachFile([inventory], offenders: [inventory.replacing("`GlassScrim`", with: ""), inventory.replacing("`CardMarks.edgePadding`", with: "")]) { file in
                Self.rows.flatMap { row -> [String] in
                    guard let line = file.lines.first(where: { $0.hasPrefix(row.start) }) else { return ["no row \(row.start)"] }
                    return row.names.filter { !line.contains($0) }.map { "\(row.start) leaves out \($0)" }
                }
            }
        }

        static let guides = ["home-and-away.md", "home-and-away.de.md", "home-and-away.fr.md"].map { "docs/" + $0 }

        @Test("the guide for home and away stands in three languages, each with its ways")
        func theGuideStandsInThreeLanguages() throws {
            Fence.eachFile(try Tree.shared.files(Self.guides), offenders: [TreeFile(path: Self.guides[0], text: "Tailscale")]) { file in
                ["Tailscale", "WireGuard"].filter { !file.text.contains($0) }.map { "leaves out \($0)" }
            }
        }

        /// A literal the code hands to the catalog: named as localized, or
        /// the text of a view, a control or one of the app's own parts.
        static let sentence = Pattern(#"(?:\b(?:localized|sentence|oneLiner|emptyTitle|emptyText|failedText|shortTitle):|\b(?:Text|Label|Button|LabeledContent|WorkingLine|EmptyStateView|TextField|SecureField|Section|Picker|AppSwitch|LocalizedStringResource|navigationTitle|alert|confirmationDialog)\()\s*"((?:[^"\\\n]|\\.)*)""#)

        @Test("every sentence the code looks up by a plain key is in the catalog")
        func everyLiteralKeyIsInTheCatalog() throws {
            let known = Set(try StringCatalog.keys(of: try Tree.shared.file(Self.catalog)))
            func missing(_ file: TreeFile) -> [String] {
                Self.sentence.matches(in: SourceFences.CatalogFenceTests.unescaped(file.code)).map { $0[1] }
                // An interpolation's key is a format the source does not say.
                .filter { !$0.contains("\\(") && $0.contains(where: \.isLetter) }
                .map { $0.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\\\", with: "\\") }
                .filter { !known.contains($0) }
            }
            let offender = TreeFile(path: "Sources/X.swift", text: #"let a = String(localized: "No such \"sentence\" here")"#)
            let spoken = [#"LoadFailedView(form: .line, sentence: "No such sentence") {"#, #"Text("No such sentence")"#, #"Label("No such sentence", systemImage: "x")"#,
                          "Button(\n    \"No such sentence\"", #".navigationTitle("No such sentence")"#].map { TreeFile(path: "Sources/X.swift", text: $0) }
            try Fence.eachFile(Tree.shared.sources(), offenders: [offender] + spoken, rule: missing)
            #expect(missing(TreeFile(path: "", text: #"Text(verbatim: "Gone"); Text("-")"#)).isEmpty)
            #expect(missing(TreeFile(path: "", text: #"// String(localized: "Gone")"#)).isEmpty)
            #expect(missing(TreeFile(path: "", text: #"String(localized: "Gone \(count) times")"#)).isEmpty)
            // A character written by its number is that character in the catalog.
            #expect(missing(TreeFile(path: "", text: #"Text("\u{2018}No\u{2019} such")"#)) == ["\u{2018}No\u{2019} such"])
        }

        /// A `Label` shows a `String` as it stands, so a source named in
        /// words has to look its name up; a product keeps its own.
        static let products: Set<String> = ["Audiobookshelf", "Subsonic", "Jellyfin", "gpodder", "Pinchflat", "Radio Browser"]

        @Test("a source on a media type's page is named in the person's language unless it is a product")
        func theSourcesAreNamedInThePersonsLanguage() throws {
            let file = try Tree.shared.file("Sources/Models/MediaTypeSources.swift")
            Fence.eachFile([file], offenders: [file.replacing("String(localized: \"Local Files\")", with: "\"Local Files\"")]) { file in
                file.code.matches(of: /title:\s*"([^"]*)"/).map { String($0.1) }
                    .filter { !Self.products.contains($0) }.map { "\($0) is shown untranslated" }
            }
        }
    }
}
