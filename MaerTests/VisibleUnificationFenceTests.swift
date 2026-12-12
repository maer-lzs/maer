// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The places that did one thing in two ways with a visible difference
/// now do it in one: each fence holds the one way.
struct VisibleUnificationFenceTests {
    private static func code(_ path: String) throws -> String {
        try FetchAnswerTests.squeezedSource(path)
    }

    @Test("the downloads of the podcast tab do not expand in place: the heading leads to the page with all", .needsTheSources)
    func downloadsLeadToTheirPage() throws {
        let text = try Self.code("Sources/Views/PodcastsView.swift")
        #expect(!text.contains("Show All (\\(downloaded.count))"))
    }

    @Test("a catalog tile offers Play, Play Next and Play Last everywhere, from one tile", .needsTheSources)
    func oneCatalogTile() throws {
        let files = ["Sources/Views/CatalogSourcePage.swift", "Sources/Views/FreeAudiobooksPage.swift", "Sources/Views/CatalogMixRow.swift"]
        let count = try files.map { try Self.code($0).components(separatedBy: "Label(\"Play\", systemImage: \"play.fill\")").count - 1 }.reduce(0, +)
        #expect(count == 0, "a catalog tile builds its own menu")
    }

    @Test("the catalog pages page by one rule", .needsTheSources)
    func oneCatalogPaging() throws {
        #expect(!(try Self.code("Sources/Views/CatalogSourcePage.swift")).contains("languageFallback = unfiltered"))
    }

    @Test("the radio tab and My Stations show their cards through the one row, and the page orders anew on a star", .needsTheSources)
    func oneRadioCardRow() throws {
        let files = ["Sources/Views/Radio/RadioView.swift", "Sources/Views/Radio/RadioMyStationsPage.swift"]
        let count = try files.map { try Self.code($0).components(separatedBy: "RadioStationCard(").count - 1 }.reduce(0, +)
        #expect(count == 0, "a station card built beside the row")
    }

    @Test("an episode's line is built once, for the row and the page", .needsTheSources)
    func oneEpisodeMetaLine() throws {
        let files = ["Sources/Views/Podcasts/PodcastComponents.swift", "Sources/Views/Podcasts/PodcastEpisodeDetailView.swift"]
        let count = try files.map { try Self.code($0).components(separatedBy: "parts.append(String(localized: \"Played\"))").count - 1 }.reduce(0, +)
        #expect(count == 0, "an episode line built beside the one rule")
    }

    @Test("a line that says the app is at work is one line, grey everywhere", .needsTheSources)
    func oneWorkingLine() {
        var found: [String: Int] = [:]
        for (name, text) in ProjectFileIntegrityTests.sourceTexts() {
            let count = text.components(separatedBy: "HStack { ProgressView(); Text(").count - 1
            if count > 0 { found[name] = count }
        }
        #expect(found.isEmpty, "a working line built beside the one: \(found)")
    }

    @Test("the three source forms test their connection by one rule and end on one footer, gpodder with the local network button", .needsTheSources)
    func oneSourceFormBackbone() throws {
        let files = ["Sources/Views/JellyfinSourceView.swift", "Sources/Views/GPodderSettingsView.swift", "Sources/Views/SubsonicSourceView.swift"]
        let count = try files.map { try Self.code($0).components(separatedBy: "setStatus(err ?? String(localized: \"Connected.\"), isError: err != nil)").count - 1 }.reduce(0, +)
        #expect(count == 0, "a connection test beside the one rule")
        #expect(try Self.code("Sources/Views/GPodderSettingsView.swift").contains("SourceStatusFooter("))
    }

    @Test("a LibriVox feed's cover is read by the podcast rule, no second reader", .needsTheSources)
    func oneFeedImageReader() {
        let count = ProjectFileIntegrityTests.sourceTexts().map { $0.text.components(separatedBy: "extractItunesImage").count - 1 }.reduce(0, +)
        #expect(count == 0, "a second reader of a feed's image")
    }

    @Test("the charts of a genre chip are asked by one rule, where a cancel is no failure", .needsTheSources)
    func oneChartPool() {
        let count = ProjectFileIntegrityTests.sourceTexts(in: ["Sources/Views"]).map { $0.text.components(separatedBy: "topPodcasts(genreId:").count - 1 }.reduce(0, +)
        #expect(count == 0, "a chart pool asked beside the one rule")
    }
}
#endif
