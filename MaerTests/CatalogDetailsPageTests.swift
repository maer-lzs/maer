// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// "Details" on a catalogue tile opens the title's page, the one the full
/// player's source tap opens; no surface presents a floating details sheet.
struct CatalogDetailsPageTests {
    @Test("Details picks the page like the player: song to the release, album to the album page, reading to the book page")
    func detailsPicksThePlayersPage() {
        // A release not started yet on a music surface: its album page.
        guard case .catalogAlbum(let album) = CatalogDetailsPage.target(
            itemId: "lva:MIXG032", startedForm: nil, unstartedForm: .album) else {
            Issue.record("an unstarted release on a music surface leads to a book page"); return
        }
        #expect(album == "lva:MIXG032")
        // Started as a work, the started form wins over the surface.
        guard case .catalogBook(let work) = CatalogDetailsPage.target(
            itemId: "lva:otr_x", startedForm: .work, unstartedForm: .album) else {
            Issue.record("a work started as one leads to the album page"); return
        }
        #expect(work == "lva:otr_x")
        // A song opens its release.
        let song = CatalogSongID.make(album: "lva:MIXG032", index: 3)
        guard case .catalogAlbum(let release) = CatalogDetailsPage.target(
            itemId: song, startedForm: nil, unstartedForm: .album) else {
            Issue.record("a song does not lead to its release"); return
        }
        #expect(release == "lva:MIXG032")
        // A reading is a book whatever the surface names.
        guard case .catalogBook = CatalogDetailsPage.target(
            itemId: "lv:59", startedForm: nil, unstartedForm: .album) else {
            Issue.record("a LibriVox reading leads to the album page"); return
        }
        guard case .catalogAlbum = CatalogDetailsPage.target(
            itemId: "jam:991", startedForm: nil, unstartedForm: nil) else {
            Issue.record("a Jamendo title leads to a book page"); return
        }
    }

    @Test("the page of a Jamendo title names the provider and leads to the source", .ownCatalog)
    @MainActor func aJamendoPageNamesItsProvider() throws {
        let track = JamendoTrack(id: "7", name: "T", artist_name: "A", image: nil, audio: nil,
                                 shareurl: "https://www.jamendo.com/track/7", duration: 60)
        let title = try #require(FreeCatalogProvider.shared.remember(track: track))
        func page(_ id: String) -> ArchiveSeriesPage {
            ArchiveSeriesPage(itemId: id, flavor: .album, playerCoordinator: CoordinatorRig.make(provider: MockProvider()))
        }
        let links = ViewParts.drawn(in: page(title.id).sourceLines) { $0 as? URL }
        #expect(links.map(\.absoluteString) == ["https://www.jamendo.com/track/7"])
        #expect(ViewParts.drawn(in: page("jam:unknown").sourceLines) { $0 as? URL }.isEmpty, "a title without a page links somewhere")

        // The head carries both: the rights section, whose line names the
        // provider, and the link.
        let detail = LibraryItemDetail(id: title.id, media: LibraryItemMedia(metadata: nil, duration: nil, chapters: nil, tracks: nil),
                                       userMediaProgress: nil)
        let head = String(reflecting: type(of: page(title.id).header(detail)))
        #expect(head.contains(String(reflecting: CatalogRightsSection.self)), "the head names no rights")
        #expect(head.contains(String(reflecting: type(of: page(title.id).sourceLines))), "the head links no source")
        #expect(CatalogRightsLine.of(itemId: title.id, licence: nil, year: nil) == .jamendo)
    }
}
#endif
