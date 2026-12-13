// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The collected findings of one row: each surface reads its one rule.
struct CollectedRowFenceTests {
    private static func code(_ path: String) throws -> String {
        try FetchAnswerTests.squeezedSource(path)
    }

    private static func raw(_ path: String) throws -> String {
        try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8)
    }

    @Test("a statement about one kind is a ChoiceStatement; no second type says the same", .needsTheSources)
    func oneStatementType() {
        let found = ProjectFileIntegrityTests.sourceTexts().filter { $0.1.contains("VariantStatement") }.map { $0.name }
        #expect(found.isEmpty, "a twin of ChoiceStatement: \(found)")
    }

    @Test("the reason at the encode of a playlist entry names what can fail", .needsTheSources)
    func encodeReasonIsTrue() throws {
        let text = try Self.raw("Sources/Networking/CloudKitPlaylistCarrier.swift")
        #expect(!text.contains("a dictionary of plist values always encodes"))
        #expect(text.contains("NaN"))
    }

    @Test("a line that says the app is at work is the one line, wherever a spinner stands before a sentence", .needsTheSources)
    func everyWorkingLineIsTheOne() throws {
        // A spinner directly before a sentence, with its modifiers, in any
        // spelling: the class, not one way of writing it.
        let pattern = try NSRegularExpression(
            pattern: #"ProgressView\(\)(\s*\.[A-Za-z]+\([^()]*(\([^()]*\))?[^()]*\))*\s*;?\s*(if [^{]*\{\s*)?Text\("#)
        // The one line itself, and the player's cover: white on the dark
        // veil over the picture, where grey would not read.
        let allowed: [String: Int] = ["WorkingLine.swift": 1, "PlayerView.swift": 1]
        var found: [String: Int] = [:]
        for (name, text) in ProjectFileIntegrityTests.sourceTexts() {
            let squeezed = FetchAnswerTests.squeezed(text)
            let count = pattern.numberOfMatches(in: squeezed, range: NSRange(squeezed.startIndex..., in: squeezed))
            if count > 0 { found[name] = count }
        }
        #expect(found == allowed, "a working line built beside the one: \(found)")
    }

    @Test("both tabs head their downloads with the row heading to the page of all; none expands in place", .needsTheSources)
    func downloadsAlike() throws {
        for path in ["Sources/Views/PodcastsView.swift", "Sources/Views/LibraryView.swift"] {
            let page = try Self.code(path)
            #expect(page.contains(#"RowHeading(title: "Downloads list""#), "\(path)")
            #expect(!page.contains("downloadedExpanded"), "\(path)")
        }
    }

    @Test("every written feed login is checked; only a removal stays unread", .needsTheSources)
    func feedLoginWritesAreChecked() throws {
        var unread: [String] = []
        for (name, text) in ProjectFileIntegrityTests.sourceTexts() {
            let squeezed = FetchAnswerTests.squeezed(text)
            var rest = squeezed[...]
            while let hit = rest.range(of: "PodcastFeedAuth.set(") {
                let before = squeezed[..<hit.lowerBound].suffix(8)
                let call = squeezed[hit.lowerBound...].prefix(160)
                let removal = call.contains(#"user: "", password: """#)
                let read = ["guard ", "if ", "if !", "= ", "return "].contains { before.hasSuffix($0) }
                if !removal && !read { unread.append(name) }
                rest = squeezed[hit.upperBound...]
            }
        }
        #expect(unread.isEmpty, "a feed login written without reading whether it landed: \(unread)")
    }

    @Test("a new API key is a draft like a new password", .needsTheSources)
    func apiKeyIsADraft() throws {
        #expect(try Self.code("Sources/Views/SubsonicSourceView.swift").contains("keyField: apiKey"))
    }

    @Test("without a signed-in audiobook server no library is asked, and no failure is said", .needsTheSources)
    func librivoxAsksOnlyASignedInServer() throws {
        #expect(try Self.code("Sources/Providers/LibriVoxImporter.swift").contains("LibriVoxTargets.of("))
    }

    /// Every page of a source, and every way behind one that reads what a
    /// person typed into a field.
    nonisolated static let typedFieldReaders = [
        "Sources/Views/GPodderSettingsView.swift", "Sources/Views/ABSSourceView.swift",
        "Sources/Views/JellyfinSourceView.swift", "Sources/Views/SubsonicSourceView.swift",
        "Sources/Views/PodcastSourceView.swift", "Sources/Views/RadioSourceView.swift",
        "Sources/Views/MaerSyncSettingsView.swift", "Sources/Views/PodcastsView.swift",
        "Sources/Views/Podcasts/PodcastShowView.swift", "Sources/Models/SourceReadiness.swift",
        "Sources/Networking/MaerSyncSignIn.swift", "Sources/Networking/JellyfinClient.swift",
        "Sources/ViewModels/AuthViewModel.swift", "Sources/Views/SetupView.swift",
        "Sources/Views/Podcasts/ForeignImportSheet.swift",
    ]

    @Test("a source page reads a typed address or user by the one rule of the draft, line breaks aside", .needsTheSources,
          arguments: typedFieldReaders)
    func typedFieldsByOneRule(_ path: String) throws {
        let text = try Self.raw(path)
        #expect(!text.contains(".trimmingCharacters(in: .whitespaces)"), "a field read without line breaks aside")
        #expect(!text.contains(".trimmingCharacters(in: .whitespacesAndNewlines)"), "a field trimmed by hand, past the rule")
    }

    /// The fields a button of these pages names raw before `.isEmpty`. A
    /// password stays raw, a password of spaces is a password; a list is no
    /// typed field.
    nonisolated static func rawEmptyFields(in text: String) -> [String] {
        let receiver = try! NSRegularExpression(pattern: #"(\w+)\.isEmpty"#)
        var found: [String] = []
        for line in text.split(separator: "\n").map(String.init) where line.contains(".disabled(") {
            for match in receiver.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                guard let range = Range(match.range(at: 1), in: line) else { continue }
                let name = String(line[range])
                if name.lowercased().contains("password") || name == "secret" || Self.lists.contains(name) { continue }
                found.append(name)
            }
        }
        return found
    }

    /// The lists a button of these pages asks for emptiness: the shows of the
    /// podcast page, the feeds and states an import read.
    nonisolated static let lists: Set = ["shows", "feedURLs", "states"]

    @Test("a button of a field page asks the typed field, so a field of only spaces leaves it off", .needsTheSources,
          arguments: typedFieldReaders)
    func buttonsAskTheTypedField(_ path: String) throws {
        let raw = Self.rawEmptyFields(in: try Self.raw(path))
        #expect(raw.isEmpty, "a button asks a raw field: \(raw)")
    }

    @Test("the fence of the buttons finds a raw field and lets a typed one, a password and a list pass")
    func buttonFenceCatches() {
        #expect(Self.rawEmptyFields(in: "let a = 1\n    .disabled(busy || newURL.isEmpty)\n") == ["newURL"])
        #expect(Self.rawEmptyFields(in: ".disabled(SourcePageWrite.typed(newURL).isEmpty || secret.isEmpty || newPassword.isEmpty)").isEmpty)
        #expect(Self.rawEmptyFields(in: ".disabled(PodcastSubscriptions.shared.shows.isEmpty)\nlet b = newURL.isEmpty").isEmpty)
        #expect(Self.rawEmptyFields(in: ".disabled(isApplying || (library.feedURLs.isEmpty && library.states.isEmpty))").isEmpty)
    }

    @Test("the sign-in of an audiobook server asks the typed user and token before it is offered", .needsTheSources)
    func setupAsksTypedCredentials() throws {
        let code = try Self.code("Sources/Views/SetupView.swift")
        #expect(code.contains("case .password: return !SourcePageWrite.typed(viewModel.username).isEmpty && !viewModel.password.isEmpty"),
                "a user of only spaces offers the sign-in")
        #expect(code.contains("case .token: return !SourcePageWrite.typed(viewModel.apiToken).isEmpty"),
                "a token of only spaces offers the sign-in")
    }

    @Test("the import of another app's library signs in with the typed address of the account", .needsTheSources)
    func foreignImportSendsTypedEmail() throws {
        #expect(try Self.code("Sources/Views/Podcasts/ForeignImportSheet.swift")
                    .contains("let email = SourcePageWrite.typed(email), password = password"),
                "a pasted line break goes into the sign-in")
    }

    /// The cases of a test file that read the catalog's German through
    /// `AnswerSentences` without the condition that the sources lie beside it.
    nonisolated static func unguardedCatalogReaders(in text: String) -> Int {
        text.components(separatedBy: "@Test(").dropFirst().filter { chunk in
            guard chunk.contains("AnswerSentences.") else { return false }
            let head = chunk.components(separatedBy: "func ").first ?? chunk
            return !head.contains(".needsTheSources")
        }.count
    }

    @Test("every case that reads the catalog's German asks first whether the sources lie beside it", .needsTheTests)
    func catalogReadersAskForTheSources() throws {
        let files = ProjectFileIntegrityTests.sourceTexts(in: ["MaerTests"])
        try #require(files.count > 100, "the fence read no test file")
        // This file holds the probe of the fence, an unguarded case in a string.
        let offenders = files.filter { $0.name != "CollectedRowFenceTests.swift" && Self.unguardedCatalogReaders(in: $0.text) > 0 }
            .map(\.name)
        #expect(offenders.isEmpty, "a case reads the catalog without asking for the sources: \(offenders)")
    }

    @Test("the fence of the catalog readers finds a case without the condition and lets one with it pass")
    func catalogFenceCatches() {
        let body = "func a() throws { #expect(try AnswerSentences.german(\"x\") == \"y\") }"
        #expect(Self.unguardedCatalogReaders(in: "@Test(\"a\")\n" + body) == 1)
        #expect(Self.unguardedCatalogReaders(in: "@Test(\"a\", .needsTheSources)\n" + body) == 0)
        #expect(Self.unguardedCatalogReaders(in: "@Test(\"b\")\nfunc b() { #expect(true) }") == 0)
    }

    @Test("every page of a source stands in the list of the typed fields", .needsTheSources)
    func everySourcePageIsFenced() throws {
        let views = SourceTree.root.appendingPathComponent("Sources/Views")
        let pages = try FileManager.default.contentsOfDirectory(atPath: views.path)
            .filter { $0.hasSuffix("SourceView.swift") }.map { "Sources/Views/\($0)" }
        #expect(!pages.isEmpty, "the fence read the pages")
        #expect(Set(pages).subtracting(Self.typedFieldReaders).isEmpty, "a source page outside the fence")
    }

    @Test("an own radio station is kept by the one rule of the draft", .needsTheSources)
    func ownStationByOneRule() throws {
        let code = try Self.code("Sources/Models/RadioModels.swift")
        let start = try #require(code.range(of: "static func manualStation("))
        let body = String(code[start.upperBound...].prefix(500))
        #expect(!body.contains(".trimmingCharacters(in: .whitespaces)"), "the station read without line breaks aside")
    }

    @Test("a pasted line break at the end of an own station stays out of its name and stream")
    func ownStationWithoutLineBreak() throws {
        let station = try #require(RadioMapping.manualStation(name: "Radio Eins\n", urlString: "https://stream.example.org/live\n"))
        #expect(station.name == "Radio Eins")
        #expect(station.streamURL == "https://stream.example.org/live")
    }

    @Test("a field holding only a line break is an empty field to the readiness")
    func readinessReadsLineBreakAsEmpty() {
        #expect(SourceReadiness.missing(active: true, sourceEnabled: true, servesAnything: true,
                                        address: "\n", username: "hoerer") == .address)
        #expect(SourceReadiness.missing(active: true, sourceEnabled: true, servesAnything: true,
                                        address: "https://music.example.org", username: "\n") == .account)
    }

    @Test("no comment of the removed expanded downloads shelf stands over another declaration", .needsTheSources)
    func noDanglingShelfComment() throws {
        #expect(!(try Self.raw("Sources/Views/LibraryView.swift")).contains("Downloaded shelf expanded past its capped count"))
    }
}
#endif
