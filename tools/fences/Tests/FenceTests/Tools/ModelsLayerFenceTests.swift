// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A rule in `Sources/Models` is handed what it decides on. It never asks the
    /// session or the router, and it names the types of the layers above it on no
    /// more lines than the stock says.
    @Suite struct ModelsLayerFenceTests {
        /// The names a model may not reach: the session and its door.
        static let upward = ["AppSession", "ItemRouter", "itemRouter"]

        @Test("no rule in Models asks the session or the router")
        func noModelAsksTheSession() throws {
            try Fence.eachFile(Tree.shared.files(in: ["Sources/Models"]), offenders: [
                .planted("isPossible(AppSession.shared.provider(for: id).capabilities)", at: "Sources/Models/Planted.swift"),
                .planted("let r = ItemRouter.live", at: "Sources/Models/Planted.swift"),
            ]) { file in Self.upward.filter { file.text.contains($0) && file.uncommented.contains($0) }.map { "asks \($0)" } }
            let comment = TreeFile.planted("/// asks `AppSession` nowhere\nlet x = 1 // not AppSession")
            #expect(!comment.uncommented.contains("AppSession"))
        }

        // STOCK WITHOUT SINGLE REASONS: one sentence covers every entry, each is the count of
        // the grips that stood when the fence was built, none chosen on its own.
        static let upwardStock: [String: Int] = [
            "AppStorageKeys.swift": 22,
            "CatalogStockSurfaces.swift": 3,
            "ContinueHidden.swift": 2,
            "ContinueSources.swift": 1,
            "DerivedStores.swift": 4,
            "FreeCatalog.swift": 1,
            "FreeTwin.swift": 1,
            "LibraryRowDiff.swift": 1,
            // The totals write on the one row chain, and an outward name is
            // matched against the known episodes.
            "ListeningStats.swift": 33,
            "ListeningStatsSync.swift": 2,
            "MediaDownloadOffer.swift": 1,
            "PlaylistDestination.swift": 1,
            "RadioGenreSources.swift": 8,
            // The seventh is the one door every list of stations is written
            // through: a sign-in goes to the keychain there.
            "RadioModels.swift": 7,
            "RecentSearches.swift": 3,
        ]

        private static let kinds = #"(?:(?:public|private|fileprivate|internal|final|nonisolated|indirect|@\w+(?:\([^)\n]*\))?)[ \t]+)*(?:struct|class|enum|protocol|actor|typealias)[ \t]+([A-Za-z_][A-Za-z0-9_]*)"#
        /// The types a file declares: at its top level only, and at any depth (a
        /// nested `Entry` of a model is a model's own name).
        static let topLevel = Pattern("(?m)^" + kinds)
        static let anyDepth = Pattern("(?m)^[ \\t]*" + kinds)

        private static let blocks = Pattern(#"/\*[\s\S]*?\*/"#)
        private static let longTexts = Pattern(#""""[\s\S]*?""""#)
        private static let texts = Pattern(#""(?:[^"\\\n]|\\.)*""#)

        /// The lines of code that name one of `names` as a whole word: block
        /// comments, the contents of texts and line comments are no code.
        static func reachingLines(in text: String, names: Set<String>) -> Int {
            let bare = texts.replacing(in: longTexts.replacing(in: blocks.replacing(in: text, with: ""), with: "\"\""), with: "\"\"")
            return bare.split(separator: "\n").filter { line in
                let code = line.range(of: "//").map { line[..<$0.lowerBound] } ?? line
                return code.split { !($0 == "_" || $0.isASCII && ($0.isLetter || $0.isNumber)) }.contains { names.contains(String($0)) }
            }.count
        }

        @Test("Models names the layers above it on no more lines per file than the stock says")
        func modelsReachUpNoMoreThanTheStock() throws {
            let models = try Tree.shared.files(in: ["Sources/Models"])
            let upper = try Tree.shared.files(in: ["Views", "ViewModels", "Providers", "Networking", "Storage"].map { "Sources/" + $0 })
            let names = Set(upper.flatMap { Self.topLevel.matches(in: $0.text) }.map { $0[1] })
                .subtracting(models.flatMap { Self.anyDepth.matches(in: $0.text) }.map { $0[1] })
            #expect(names.isSuperset(of: ["PlayerViewModel", "MaerDatabase"]), "the layers above were not read")
            Fence.stock(models, Self.upwardStock, offenders: [
                .planted("let a = PlayerViewModel.self", at: "Sources/Models/Planted.swift"),
            ]) { Self.reachingLines(in: $0.text, names: names) }
        }

        @Test("the reader sees code: no comment, no text, no longer name, and a type by its depth")
        func theReader() {
            let text = """
                let a = PlayerViewModel.self
                // PlayerViewModel in a comment
                let s = "PlayerViewModel in a string"
                /* PlayerViewModel */ let b = 1
                let c = PlayerViewModelX.self
                let d = 1 // PlayerViewModel at the end
                """
            #expect(Self.reachingLines(in: text, names: ["PlayerViewModel"]) == 1)
            let declared = "struct A {}\n    enum B {}\n@MainActor final class C {}\nnonisolated enum D {}"
            #expect(Self.topLevel.matches(in: declared).map { $0[1] } == ["A", "C", "D"])
            #expect(Self.anyDepth.matches(in: declared).map { $0[1] } == ["A", "B", "C", "D"])
        }
    }
}
