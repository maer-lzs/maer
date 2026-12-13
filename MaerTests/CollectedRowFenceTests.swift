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
    ]

    @Test("a source page reads a typed address or user by the one rule of the draft, line breaks aside", .needsTheSources,
          arguments: typedFieldReaders)
    func typedFieldsByOneRule(_ path: String) throws {
        let text = try Self.raw(path)
        #expect(!text.contains(".trimmingCharacters(in: .whitespaces)"), "a field read without line breaks aside")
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
