// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Hashes, stamps and the catalog's language fallback, each in one place.
struct OneSharedPlaceCTests {
    private static func text(_ path: String) throws -> String {
        try SourceTree.text(SourceTree.root.appendingPathComponent(path))
    }

    /// The sources, without the snapshot the widget compiles on its own.
    private static func count(_ needles: [String]) -> Int {
        ProjectFileIntegrityTests.sourceFiles()
            .filter { $0.path.contains("/Sources/") && $0.lastPathComponent != "WidgetShared.swift" }
            .compactMap { try? SourceTree.text($0) }
            .reduce(0) { total, text in total + needles.reduce(0) { $0 + text.components(separatedBy: $1).count - 1 } }
    }

    @Test("FNV-1a from both bases, the hue of an id, the seeded shuffle")
    func theStableHash() {
        #expect(StableHash.fnv1a64("") == 0xcbf29ce484222325)
        #expect(StableHash.fnv1a64("a") == 0xaf63dc4c8601ec8c)
        #expect(StableHash.fnv1a64("", basis: StableHash.legacyBasis) == 0x14650fb0739d0383)
        #expect(StableHash.fnv1a64("a", basis: StableHash.legacyBasis) == 0x44bd8ad473cd9906)
        #expect(PodcastIdentity.stableHash("") == "14650fb0739d0383")
        var once = RediscoverSections.SplitMix64(seed: 1)
        var twice = RediscoverSections.SplitMix64(seed: 1)
        let first = StableHash.seededShuffle(["a", "b", "c", "d"], using: &once)
        #expect(first == StableHash.seededShuffle(["a", "b", "c", "d"], using: &twice))
        #expect(Set(first) == ["a", "b", "c", "d"])
        #expect(StableHash.seededShuffle(["x"], using: &once) == ["x"])
        let hue = StableHash.hue(for: "pl1")
        #expect(hue >= 0 && hue < 1 && hue == StableHash.hue(for: "pl1"))
    }

    @Test("a stamp in seconds or milliseconds by one threshold")
    func theEpochStamp() {
        #expect(EpochStamp.seconds(1_700_000_000_000) == 1_700_000_000)
        #expect(EpochStamp.seconds(1_700_000_000) == 1_700_000_000)
        #expect(EpochStamp.milliseconds(1_700_000_000) == 1_700_000_000_000)
        #expect(EpochStamp.milliseconds(-5) == 0)
        #expect(ContinueHidden.seconds(5e9) * 1000 == ListeningMoment.normalizedMs(5e9), "two readers of one stamp disagree")
    }

    private nonisolated static func work(_ id: Int) -> GutenbergClient.Book {
        GutenbergClient.Book(id: id, title: "Work \(id)", authors: nil, languages: ["en"], formats: [:], subjects: nil)
    }

    @Test("the first page in every language only when nothing came back in the chosen ones")
    func theLanguageFallback() async throws {
        // The catalog answers with a work that names the question.
        let seam = GutenbergSeam(audiobooks: { languages, page in [Self.work(languages.isEmpty ? 100 + page : 1)] })
        #expect(try await seam.unfilteredFirstPage(after: [], codes: ["de"])?.map(\.id) == [101], "asked in the chosen language again, or another page")
        #expect(try await seam.unfilteredFirstPage(after: [], codes: []) == nil, "asked twice in every language")
        #expect(try await seam.unfilteredFirstPage(after: [Self.work(1)], codes: ["de"]) == nil, "asked although works came back")
    }

    @Test("a server's timestamp to whole seconds")
    func theServerSeconds() {
        #expect(ServerTimestamp.seconds("2025-03-26T22:26:49.315688846Z") == 1_743_028_009)
        #expect(ServerTimestamp.seconds(nil) == nil)
        #expect(ServerTimestamp.seconds("2025-03-26 22:26:49Z") == nil)
    }
}
#endif
