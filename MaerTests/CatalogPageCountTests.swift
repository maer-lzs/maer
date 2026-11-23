// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What the page of a catalogue title counts: an album and a single track
/// count tracks, a curated series (old time radio) episodes, a reading
/// (LibriVox, Gutenberg, an audiobook of the archive) chapters. While the
/// collections of an archive item are not known, the page keeps episodes.
struct CatalogPageCountTests {
    @Test("tracks for music, episodes for a series, chapters for a reading")
    func noun() {
        let archive = FreeCatalog.archivePrefix + "thuvia3_librivox"
        #expect(ArchiveSeriesPage.countNoun(itemId: archive, isAlbum: true, curatedSeries: false) == .tracks)
        #expect(ArchiveSeriesPage.countNoun(itemId: MusopenCatalog.prefix + "1", isAlbum: false, curatedSeries: nil) == .tracks)
        #expect(ArchiveSeriesPage.countNoun(itemId: archive, isAlbum: false, curatedSeries: true) == .episodes)
        #expect(ArchiveSeriesPage.countNoun(itemId: archive, isAlbum: false, curatedSeries: false) == .chapters)
        #expect(ArchiveSeriesPage.countNoun(itemId: archive, isAlbum: false, curatedSeries: nil) == .episodes,
                "an archive item of unknown collections keeps the page's word")
        #expect(ArchiveSeriesPage.countNoun(itemId: FreeCatalog.librivoxPrefix + "1", isAlbum: false, curatedSeries: nil) == .chapters)
        #expect(ArchiveSeriesPage.countNoun(itemId: FreeCatalog.gutenbergPrefix + "1", isAlbum: false, curatedSeries: nil) == .chapters)
    }

    @Test("the page counts by the rule, with the plural forms of chapters in every language", .needsTheSources)
    func pageAndCatalog() throws {
        let page = SyncContractFenceTests.stripped(try String(
            contentsOf: SourceTree.root.appendingPathComponent("Sources/Views/CatalogSourcePage.swift"), encoding: .utf8))
        #expect(page.contains("Self.countNoun(itemId: itemId, isAlbum: effectiveFlavor == .album, curatedSeries: catalogFacts.curatedSeries(itemId))"))
        #expect(page.contains("\"\\(tracks.count) chapters\""))
        let catalog = try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/Localizable.xcstrings"), encoding: .utf8)
        #expect(catalog.contains("\"%lld chapters\" : {"))
        for word in ["%lld Kapitel", "%lld capítulos", "%lld chapitres", "%lld capitoli", "%lld chapter\""] {
            #expect(catalog.contains(word), "\(word)")
        }
    }
}
#endif
