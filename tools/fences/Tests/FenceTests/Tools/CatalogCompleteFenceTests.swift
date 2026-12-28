// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// Every text of the app stands in every language the project knows. A key
    /// that is not to be translated and one the code no longer names are left
    /// out.
    @Suite struct CatalogCompleteFenceTests {
        static let languages = ["de", "es", "fr", "it"]

        @Test("every text of the app has its value in German, Spanish, French and Italian")
        func everyTextInEveryLanguage() throws {
            let files = try Tree.shared.files(["Sources/Localizable.xcstrings"])
            let half = #"{"strings": {"Export failed.": {"localizations": {"de": {"stringUnit": {"value": "a"}}}}}}"#
            try Fence.eachFile(files, offenders: [half, #"{"strings": {"New": {}}}"#].map { TreeFile.planted($0, at: files[0].path) }) { file in
                let known = Dictionary(grouping: try StringCatalog.values(of: file), by: \.key).mapValues { Set($0.map(\.language)) }
                return try StringCatalog.translatedKeys(of: file).compactMap { key in
                    let missing = Self.languages.filter { !(known[key] ?? []).contains($0) }
                    return missing.isEmpty ? nil : "\(key.prefix(60)): \(missing)"
                }
            }
        }

        /// A new text may wait for its translation. Until then the words of
        /// before or the English stand in its place, marked `new`, and it is
        /// counted here, so none ships unseen.
        static let waitingTexts = 68

        /// Spanish and Italian leave a Release build, French goes out with
        /// every version (`scripts/store-languages.sh`).
        @Test("no French text waits for its translation")
        func frenchIsWhole() throws {
            func waiting(in language: String, _ value: String) -> TreeFile {
                .planted(#"{"strings": {"New": {"localizations": {"\#(language)": \#(value)}}}}"#, at: "Sources/Localizable.xcstrings")
            }
            let open = #"{"stringUnit": {"state": "new", "value": "New"}}"#
            let plural = #"{"variations": {"plural": {"one": {"stringUnit": {"state": "new", "value": "New"}}}}}"#
            try Fence.eachFile(Tree.shared.files(StringCatalog.paths), offenders: [waiting(in: "fr", open), waiting(in: "fr", plural)]) { file in
                try StringCatalog.openKeys(of: file, in: "fr").map { "waits for its French: \($0.prefix(80))" }
            }
            #expect(try StringCatalog.openKeys(of: waiting(in: "es", open), in: "fr").isEmpty, "Spanish and Italian may wait")
        }

        @Test("the texts that wait for their translation stand at their stock")
        func openTextsStandAtTheirStock() throws {
            func waiting(_ state: String, in language: String = "es") -> TreeFile {
                .planted(#"{"strings": {"New": {"localizations": {"\#(language)": {"variations": {"plural": {"one": {"stringUnit": {"state": "\#(state)", "value": "New"}}}}}}}}}"#,
                         at: "Sources/Localizable.xcstrings")
            }
            try Fence.eachFile(Tree.shared.files(["Sources/Localizable.xcstrings"]), offenders: [waiting("new")]) { file in
                [StockDrift.total(try StringCatalog.openKeys(of: file).count, stock: Self.waitingTexts)].compactMap { $0 }
            }
            #expect(try StringCatalog.openKeys(of: waiting("new")) == ["New"])
            #expect(try StringCatalog.openKeys(of: waiting("needs_review")).isEmpty)
            #expect(try StringCatalog.openKeys(of: waiting("new", in: "en")).isEmpty, "the English of a plural form is no translation")
        }
    }
}
