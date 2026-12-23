// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What a person typed into a field is read by the one rule of the
    /// draft (`SourcePageWrite.typed`): a line break a paste left is no
    /// part of it, and a field of only spaces is empty.
    @Suite struct TypedFieldFenceTests {
        /// The pages of the sources, and every way behind one that reads a
        /// typed field.
        static let readers = [
            "Sources/Views/GPodderSettingsView.swift", "Sources/Views/ABSSourceView.swift", "Sources/Views/JellyfinSourceView.swift",
            "Sources/Views/SubsonicSourceView.swift", "Sources/Views/PodcastSourceView.swift", "Sources/Views/RadioSourceView.swift",
            "Sources/Views/MaerSyncSettingsView.swift", "Sources/Views/PodcastsView.swift", "Sources/Views/Podcasts/PodcastShowView.swift",
            "Sources/Models/SourceReadiness.swift", "Sources/Networking/MaerSyncSignIn.swift", "Sources/Networking/JellyfinClient.swift",
            "Sources/ViewModels/AuthViewModel.swift", "Sources/Views/SetupView.swift", "Sources/Views/Podcasts/ForeignImportSheet.swift",
        ]

        /// Lists a button of these pages asks for emptiness, no fields: the
        /// shows of the podcast page, the feeds and states an import read.
        static let lists: Set<String> = ["shows", "feedURLs", "states"]

        /// The fields a button names raw before `.isEmpty`. A password stays
        /// raw: one of spaces is a password.
        static func rawFields(in file: TreeFile) -> [String] {
            file.lines.filter { $0.contains(".disabled(") }.flatMap { line in
                line.matches(of: /(\w+)\.isEmpty/).map { String($0.1) }
            }.filter { !$0.lowercased().contains("password") && $0 != "secret" && !lists.contains($0) }
        }

        static func findings(_ file: TreeFile) -> [String] {
            let trimmed = [".trimmingCharacters(in: .whitespaces)", ".trimmingCharacters(in: .whitespacesAndNewlines)"]
                .filter { file.text.contains($0) }.map { "trims by hand: \($0)" }
            return trimmed + rawFields(in: file).map { "a button asks the raw field \($0)" }
        }

        @Test("a page of a source reads its fields by the one rule, its buttons too, and every such page is held")
        func typedFieldsByOneRule() throws {
            let offenders = ["let a = field.trimmingCharacters(in: .whitespaces)", ".disabled(busy || newURL.isEmpty)"]
                .map { TreeFile(path: "Sources/Views/SetupView.swift", text: $0) }
            try Fence.eachFile(Tree.shared.files(Self.readers), offenders: offenders, rule: Self.findings)
            let pages = Tree.shared.paths.filter { $0.hasPrefix("Sources/Views/") && $0.hasSuffix("SourceView.swift") }
            #expect(!pages.isEmpty && Set(pages).isSubset(of: Self.readers), "a source page outside the fence")
        }

        @Test("the reader passes a typed field, a password and a list")
        func theReader() {
            func raw(_ text: String) -> [String] { Self.rawFields(in: TreeFile(path: "x.swift", text: text)) }
            #expect(raw(".disabled(SourcePageWrite.typed(newURL).isEmpty || secret.isEmpty || newPassword.isEmpty)").isEmpty)
            #expect(raw(".disabled(PodcastSubscriptions.shared.shows.isEmpty)\nlet b = newURL.isEmpty").isEmpty)
            #expect(raw(".disabled(isApplying || (library.feedURLs.isEmpty && library.states.isEmpty))").isEmpty)
        }

        @Test("every written feed login is read back; only a removal stays unread")
        func feedLoginWritesAreChecked() throws {
            let files = try Tree.shared.shipped().filter { $0.squeezed.contains("PodcastFeedAuth.set(") }
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "Button { PodcastFeedAuth.set(feed, user: user, password: secret) }")
            Fence.eachFile(files, offenders: [offender]) { file in
                let code = file.squeezed
                return code.ranges(of: "PodcastFeedAuth.set(").filter { hit in
                    let before = code[..<hit.lowerBound].suffix(8)
                    let removes = code[hit.lowerBound...].prefix(160).contains("user: \"\", password: \"\"")
                    return !removes && !["guard ", "if ", "if !", "= ", "return "].contains { before.hasSuffix($0) }
                }.map { _ in "a feed login written without reading whether it landed" }
            }
        }

        @Test("every case that reads the catalog's German asks first whether the sources lie beside it")
        func catalogReadersAskForTheSources() throws {
            let files = try Tree.shared.files(in: ["MaerTests"]).filter { $0.text.contains("AnswerSentences.") }
            let body = "func a() throws { #expect(try AnswerSentences.german(\"x\") == \"y\") }"
            func rule(_ file: TreeFile) -> [String] {
                file.text.components(separatedBy: "@Test(").dropFirst().filter { chunk in
                    chunk.contains("AnswerSentences.") && !(chunk.components(separatedBy: "func ").first ?? chunk).contains(".needsTheSources")
                }.map { "a case reads the catalog unasked: \($0.prefix(60))" }
            }
            Fence.eachFile(files, offenders: [TreeFile(path: "MaerTests/X.swift", text: "@Test(\"a\")\n" + body)], rule: rule)
            #expect(rule(TreeFile(path: "", text: "@Test(\"a\", .needsTheSources)\n" + body)).isEmpty)
        }
    }
}
