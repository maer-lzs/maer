// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The error paths left after the first bundle: each says what failed in a
/// line, or carries its reason where the silence is right.
struct SilentPathsTwoTests {
    private static func code(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent(path)))
    }

    private static func raw(_ path: String) throws -> String {
        try SourceTree.text(SourceTree.root.appendingPathComponent(path))
    }

    @Test("an unreadable favorite from another device stays and says so", .needsTheSources)
    func theUnreadableFavoriteHasItsReason() throws {
        let text = try Self.raw("Sources/Networking/UserChoiceCloudSync.swift")
        let start = try #require(text.range(of: "if key.hasPrefix(UserChoiceCatalog.favoritePrefix) {"))
        let body = text[start.upperBound...].prefix(500)
        // Unreadable is never empty: the favourite is kept, the line names it.
        #expect(body.contains("case .unreadable:") && body.contains("statement unreadable, kept"))
    }

    @Test("an answer of the cover lookup that does not read says so", .needsTheSources)
    func theCoverAnswerSpeaks() throws {
        let text = try Self.code("Sources/Networking/RadioArtworkService.swift")
        #expect(!text.contains("try? JSONDecoder().decode(MBRecordingResponse.self"))
    }

    @Test("a file picker that failed says so in a line", .needsTheSources,
          arguments: ["Sources/Views/LocalFilesView.swift", "Sources/Views/Podcasts/ForeignImportSheet.swift"])
    func aFailedPickerSpeaks(path: String) throws {
        #expect(try Self.code(path).contains("case .failure(let error)"))
    }

    @Test("the generic fill of the recommendations says why it failed", .needsTheSources)
    func theFillSpeaks() throws {
        let text = try Self.code("Sources/Providers/PodcastRecommendationsStore.swift")
        #expect(!text.contains("try? await pi.trending(lang: lang, categories: [])"))
        #expect(!text.contains("try? await it.topPodcasts()"))
    }
}
#endif
