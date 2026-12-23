// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The player's one place for the form of the playing title
/// (`PlayerViewModel.playingForm`): a netlabel album started by shuffle is
/// music before its start writes the mark.
@MainActor
struct PlayingFormTests {
    private func netlabelAlbum(_ identifier: String) throws -> String {
        let doc = ArchivePopularDoc(identifier: identifier, title: ArchiveStringList(["Clips and Soundboards 2"]),
                                    creator: ArchiveStringList(["Ayato"]), downloads: nil, runtime: nil,
                                    licenseurl: nil, year: nil, subject: nil,
                                    collection: ArchiveStringList(["netlabels"]))
        return try #require(FreeCatalogProvider.shared.remember(popular: doc)).id
    }

    @Test("A netlabel album from shuffle counts as music in the player before the mark is written", .ownStores)
    func aShuffledNetlabelAlbumIsMusic() throws {
        let id = try netlabelAlbum("maer-witness-playing-form-\(UUID().uuidString)")
        #expect(ListeningStore.startedForm(id) == nil, "the witness starts without a mark")
        #expect(!MediaFamily.isMusicByForm(id), "by the id alone the album reads as a book")
        let model = PlayerViewModel(provider: FreeCatalogProvider.shared, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.item = LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: "Clips and Soundboards 2", authorName: "Ayato", narratorName: nil,
                                              seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                duration: 120, chapters: nil, tracks: nil),
            userMediaProgress: nil)
        #expect(model.playingForm == .album)
        #expect(model.isMusicItem, "no parts, no book end")
        #expect(model.skipContent == .music, "the skip of a song, not thirty seconds")
        #expect(RemoteCommandRule.kind(forItem: id, markedForm: model.playingForm) == .songs, "the title keys move songs")
    }

    @Test("The rules for skip and title buttons take the form along, without a form they stay as before")
    func theRulesTakeTheForm() {
        let id = FreeCatalog.archivePrefix + "maer-witness-rules"
        #expect(PlaybackSkip.content(forItemId: id, markedForm: .album) == .music)
        #expect(PlaybackSkip.content(forItemId: id) == .spokenWord)
        #expect(PlaybackSkip.content(forItemId: id, markedForm: .work) == .spokenWord)
        #expect(RemoteCommandRule.kind(forItem: id, markedForm: .album) == .songs)
        #expect(RemoteCommandRule.kind(forItem: id) == .spoken)
    }
}
#endif
