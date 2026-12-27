// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// An opened catalogue title names itself like its tile: the player, the lock
/// screen and the widget read the title of the detail, and a title the source
/// writes in its own form reached them as it was written.
@MainActor
struct CatalogOpenedNamesTests {
    /// A provider over a folder of its own, and the folder.
    private static func provider() throws -> (provider: FreeCatalogProvider, folder: OwnFolder) {
        let folder = try OwnFolder()
        let provider = FreeCatalogProvider(ablage: Ablage(directory: folder.url))
        provider.jamendoAllowed = { true }
        return (provider, folder)
    }

    private static let artOfWar = "Art of War, The by Sun Tzu (554 - 496), version 2"

    private static func book(_ title: String) -> LibriVoxBook {
        LibriVoxBook(id: "77", title: title, language: "English", totaltimesecs: 60, url_iarchive: nil, url_librivox: nil,
                     url_rss: nil, authors: nil,
                     sections: [.init(title: "One", listen_url: "https://example.org/one.mp3", playtime: "60")], genres: nil)
    }

    private static func release(_ title: String) throws -> ArchiveDecoder.MetadataResponse {
        try ArchiveDecoder.decodeMetadata(Data("""
        {"files": [{"name": "a.mp3", "length": "60", "title": "Song, The", "format": "VBR MP3"}],
         "metadata": {"title": "\(title)"}}
        """.utf8))
    }

    @Test("an opened Jamendo track shows its title and artist as text, like its tile")
    func anOpenedTrackReadsAsText() async throws {
        let (provider, folder) = try Self.provider()
        defer { folder.remove() }
        let raw = JamendoTrack(id: "5", name: "Song &quot;Alpha&quot;", artist_name: "Salt &amp; Pepper", image: nil,
                               audio: "https://example.org/a.mp3", shareurl: nil, duration: 60)
        let tile = try #require(provider.remember(track: raw))
        let opened = try await provider.fetchItemDetail(itemId: tile.id).media.metadata
        #expect(opened?.title == "Song \"Alpha\"")
        #expect(opened?.authorName == "Salt & Pepper")
        #expect(opened?.title == tile.title, "the page and the tile name two things")
    }

    @Test("an opened LibriVox reading is called what its tile is called, and its version stays known",
          arguments: [true, false])
    func anOpenedReadingIsNamedLikeItsTile(aRowShowedIt: Bool) async throws {
        let (provider, folder) = try Self.provider()
        defer { folder.remove() }
        let id = FreeCatalog.librivoxPrefix + "77"
        provider.fetchLibriVoxBook = { _ in Self.book(Self.artOfWar) }
        if aRowShowedIt { #expect(provider.remember(book: Self.book(Self.artOfWar)).title == "The Art of War") }
        let opened = try await provider.fetchItemDetail(itemId: id)
        #expect(opened.media.metadata?.title == "The Art of War")
        #expect(provider.libraryItem(forId: id)?.title == "The Art of War")
        #expect(provider.readingVersion(forItemId: id) == 2, "the version left the title and stands nowhere")
    }

    @Test("a release of the archive opened before a row showed it is named by the rule of the tile; its songs keep the titles of their files",
          arguments: [("Yours Truly, Johnny Dollar - Single Episodes", "Yours Truly, Johnny Dollar"),
                      ("Art of War, The by Sun Tzu (554 - 496), version 2", "The Art of War"),
                      ("Plain Release", "Plain Release")])
    func anOpenedReleaseIsNamedLikeItsTile(raw: String, shown: String) async throws {
        let (provider, folder) = try Self.provider()
        defer { folder.remove() }
        let id = FreeCatalog.archivePrefix + "opened"
        let meta = try Self.release(raw)
        let songs = await provider.releaseSongs(albumId: id) { _ in meta }
        #expect(provider.libraryItem(forId: id)?.title == shown)
        #expect(songs.map(\.title) == ["Song, The"], "a song's own title was turned around")
        #expect(songs.first?.media?.metadata?.description == shown, "the song names its release otherwise")
    }

    @Test("a title kept with the source's spelling reads like its tile after a restart")
    func aKeptTitleReadsLikeItsTile() throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        func stored(_ id: String, _ title: String, _ author: String) -> String {
            #"{"id":"\#(id)","media":{"metadata":{"title":"\#(title)","authorName":"\#(author)"},"duration":60},"addedAt":null}"#
        }
        let rows = [stored("lv:77", Self.artOfWar, "Sun Tzu"), stored("jam:5", "Song &quot;Alpha&quot;", "Salt &amp; Pepper"),
                    stored("jam:6", "I <3 this > that", "A"), stored("jam:7", "It&#8217;s", "A"), stored("lva:x#0", "Song, The", "B")]
        try folder.write(Data("[\(rows.joined(separator: ","))]".utf8), to: FreeCatalogProvider.keptDocument)
        let provider = FreeCatalogProvider(ablage: Ablage(directory: folder.url))
        #expect(provider.libraryItem(forId: "lv:77")?.title == "The Art of War")
        #expect(provider.libraryItem(forId: "jam:5")?.title == "Song \"Alpha\"")
        #expect(provider.libraryItem(forId: "jam:5")?.media?.metadata?.authorName == "Salt & Pepper")
        #expect(provider.libraryItem(forId: "jam:6")?.title == "I <3 this > that", "a title that is text already was read as markup")
        #expect(provider.libraryItem(forId: "jam:7")?.title == "It\u{2019}s", "a character named by its number stays as written")
        #expect(provider.libraryItem(forId: "lva:x#0")?.title == "Song, The")
    }

    @Test("a download, a list's snapshot and the history read a stored title like its tile; a song and any other source keep their words")
    func theOtherStoredFormsReadLikeTheTile() throws {
        for (id, shown) in [("lv:77", "The Art of War"), ("lva:art_of_war", "The Art of War"),
                            ("lva:art_of_war#1", Self.artOfWar), ("book-1", Self.artOfWar), ("sub:9", Self.artOfWar)] {
            let detail = try JSONDecoder().decode(LibraryItemDetail.self, from: Data("""
            {"id":"\(id)","media":{"metadata":{"title":"\(Self.artOfWar)"},"duration":60},"userMediaProgress":null}
            """.utf8))
            let read = FreeCatalog.catalogReadable(detail)
            #expect(read.media.metadata?.title == shown && read.media.duration == 60, "\(id)")
            #expect(FreeCatalog.catalogReadable(read).media.metadata?.title == shown, "\(id) reads otherwise a second time")
            let carried = CarriedItem(id: id, title: Self.artOfWar, subtitle: "Sun Tzu")
            #expect(SyncCarried.stub(itemId: id, carried: carried).title == shown, "\(id)")
            let heard = ListenHistory.Entry(id: id, family: .book, title: Self.artOfWar, subtitle: "Sun Tzu", heardAt: 1)
            #expect(ListenHistory.readable(heard).title == shown, "\(id)")
        }
    }
}
#endif
