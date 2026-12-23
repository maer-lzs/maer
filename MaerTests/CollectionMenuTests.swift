// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The long press on an album or a playlist tile offers the same entries
/// everywhere, from one place (`CollectionMenuItems`).
struct CollectionMenuTests {
    @Test("only an archive album has songs to shuffle, a song and a Jamendo title do not")
    func onlyAnArchiveAlbumShuffles() {
        #expect(CollectionMenuItems.shuffles(catalog: "lva:some-release"))
        #expect(!CollectionMenuItems.shuffles(catalog: CatalogSongID.make(album: "lva:some-release", index: 2)))
        #expect(!CollectionMenuItems.shuffles(catalog: "jam:7"))
        #expect(!CollectionMenuItems.shuffles(catalog: "lv:123"))
    }

    @Test("a collection that can play offers its entries in one order; one that cannot keeps the playlist, the details and the download")
    func theEntriesOfACollection() {
        let menu = CollectionMenuItems.entries
        #expect(menu(true, true, true, false, true, false)
                == [.play, .playNext, .playLast, .shuffle, .addToPlaylist, .details, .removeFromListenAgain])
        #expect(menu(false, true, true, false, true, true) == [.addToPlaylist, .details, .download, .removeFromListenAgain])
        #expect(menu(true, false, false, true, true, true)
                == [.play, .addToPlaylist, .catalogDetails, .download, .removeFromListenAgain],
                "a title the queue does not take, a single song, or a catalogue title with its own page")
    }

    @Test("a catalogue tile offers shuffle for an archive album alone, and the title's page and download for each")
    func theCatalogueTilesEntries() {
        func entries(_ id: String) -> [CollectionMenuItems.Entry] {
            let item = LibraryItem(id: id, media: nil, addedAt: nil)
            return CollectionMenuItems.catalog(item, playerCoordinator: CoordinatorRig.make(provider: MockProvider())).entries
        }
        #expect(entries("lva:some-release") == [.play, .playNext, .playLast, .shuffle, .addToPlaylist, .catalogDetails,
                                                .download, .removeFromListenAgain])
        #expect(entries("jam:7") == [.play, .playNext, .playLast, .addToPlaylist, .catalogDetails,
                                     .download, .removeFromListenAgain])
    }
}
#endif
