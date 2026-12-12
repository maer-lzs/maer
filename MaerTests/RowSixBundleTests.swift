// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The radio's two stores of its own say when a save does not encode; a
/// comment says what the code does, not which answer it waits for; a list
/// without a name is not stored.
@MainActor
struct RowSixBundleTests {
    private static func radioModels() throws -> String {
        SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Models/RadioModels.swift")))
    }

    private static func body(of signature: String, in text: String) throws -> Substring {
        let start = try #require(text.range(of: signature))
        return text[start.upperBound...].prefix(700)
    }

    @Test("the cache of the discovery rows says when it does not encode", .needsTheSources)
    func theDiscoveryCacheSpeaks() throws {
        let body = try Self.body(of: "static func saveDiscovery(", in: try Self.radioModels())
        #expect(!body.contains("try? JSONEncoder().encode(cache)"), "the save swallows the failure")
        #expect(body.contains("Logger.library.error(\"RADIO discovery cache not saved"), "the save has no line")
    }

    @Test("the play counts say when they do not encode", .needsTheSources)
    func thePlayCountsSpeak() throws {
        let body = try Self.body(of: "private static func savePlayCounts(", in: try Self.radioModels())
        #expect(!body.contains("try? JSONEncoder().encode(counts)"), "the save swallows the failure")
        #expect(body.contains("Logger.library.error(\"RADIO play counts not saved"), "the save has no line")
    }

    @Test("no comment carries the answer it waits for", .needsTheSources)
    func noCommentWaitsForAWord() throws {
        var offenders: [String] = []
        for (name, text) in ProjectFileIntegrityTests.sourceTexts(in: ["Sources", "MaerTests"]) {
            let comments = text.split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("//") }
                .map { $0.drop(while: { $0 == "/" }).trimmingCharacters(in: .whitespaces) }
                .joined(separator: " ")
                .lowercased()
            if comments.contains("until the word") { offenders.append(name) }
        }
        #expect(offenders.isEmpty, "a comment says which answer it waits for: \(offenders)")
    }

    @Test("a name of only blanks is not stored, the list keeps its name")
    func aBlankNameIsNotStored() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("blank-name-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = MaerPlaylists(database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path))
        let list = store.create(name: "Evening", itemIds: ["jam:1"])
        store.rename(playlistId: list.id, to: "   \n")
        #expect(store.playlist(id: list.id)?.name == "Evening")
    }
}
#endif
