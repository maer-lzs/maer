// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The second part of the copies that now stand in one place.
struct OneSharedPlaceBTests {
    private static func text(_ path: String) throws -> String {
        try SourceTree.text(SourceTree.root.appendingPathComponent(path))
    }

    private static func count(_ needle: String, under folder: String) -> Int {
        ProjectFileIntegrityTests.sourceFiles()
            .filter { $0.path.contains("/\(folder)/") }
            .compactMap { try? SourceTree.text($0) }
            .reduce(0) { $0 + $1.components(separatedBy: needle).count - 1 }
    }

    @Test("the status line of a book is built in one place", .needsTheSources)
    func oneBookStatus() throws {
        #expect(!(try Self.text("Sources/Views/BookDetailScreen.swift").contains("listened\"))")))
    }

    @Test("the progress of an episode is read in one place", .needsTheSources)
    func oneEpisodeFraction() {
        #expect(Self.count("if case .inProgress(let", under: "Views") == 0)
    }

    @Test("the corner badge of a show cover and the mirror words stand once", .needsTheSources)
    func oneShowBadge() throws {
        let grid = try Self.text("Sources/Views/Podcasts/LatestEpisodesGrid.swift")
        #expect(!grid.contains("\"YouTube\""))
        #expect(!grid.contains("func showBadgeURL"))
    }

    @Test("the archive music rows are loaded by one function", .needsTheSources)
    func oneArchiveMusicRow() throws {
        #expect(try Self.text("Sources/ViewModels/FreeCatalogLoader.swift")
            .components(separatedBy: "popularMusic(ArchiveMusicCatalog.").count - 1 == 1)
    }

    @Test("the LIVE badge is one component", .needsTheSources)
    func oneLiveBadge() {
        #expect(Self.count("Text(verbatim: \"LIVE\")", under: "Sources") == 1)
    }

    @Test("a curated feed becomes a tile in one place", .needsTheSources)
    func oneCuratedTile() {
        #expect(Self.count("artworkURL: entry.artworkURL, feedURL: entry.feedURL", under: "Views") == 0)
    }

    @Test("a kept episode becomes an entry in one place", .needsTheSources)
    func oneKeptEntry() throws {
        #expect(!(try Self.text("Sources/Providers/RSSProvider.swift").contains("title: kept.episodeTitle")))
    }
}
#endif
