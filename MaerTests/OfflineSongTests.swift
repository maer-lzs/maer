// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The offline song (GT 3.2): a server song that lies on the device as a
/// track of a downloaded album plays offline from a Mär list too, and the
/// player and the tile answer "is it here" at the one place.
@MainActor
struct OfflineSongTests {
    static func track(_ index: Int, _ songId: String, _ duration: Double) -> ABSAudioTrack {
        ABSAudioTrack(index: index, startOffset: Double(index) * 100, duration: duration,
                      contentUrl: songId, metadata: ABSFileMetadata(size: 1))
    }

    static func album(_ id: String, songs: [String], author: String = "Beispielband") -> LibraryItemDetail {
        LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: "Album \(id)", authorName: author, narratorName: nil,
                                              seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                duration: Double(songs.count) * 100,
                chapters: songs.enumerated().map { ABSChapter(id: $0.offset, start: Double($0.offset) * 100,
                                                              end: Double($0.offset + 1) * 100, title: "Titel \($0.element)") },
                tracks: songs.enumerated().map { track($0.offset, $0.element, 100 + Double($0.offset)) }),
            userMediaProgress: nil)
    }

    // MARK: - The rule

    @Test("offline song: a song in a finished album or playlist download of the same server is found, otherwise not")
    func theIndexFindsHeldSongs() {
        let details = [
            "sub:album:A": Self.album("sub:album:A", songs: ["x", "y"]),
            "jf:playlist:P": Self.album("jf:playlist:P", songs: ["y"]),
            "sub:album:B": Self.album("sub:album:B", songs: ["z"]),
            "book-1": Self.album("book-1", songs: ["x"]),
        ]
        let index = SongInDownload.index(details: details,
                                         downloaded: ["sub:album:A", "jf:playlist:P", "book-1"])
        #expect(index["sub:song:x"] == .init(downloadId: "sub:album:A", trackIndex: 0))
        #expect(index["sub:song:y"] == .init(downloadId: "sub:album:A", trackIndex: 1))
        #expect(index["jf:song:y"] == .init(downloadId: "jf:playlist:P", trackIndex: 0),
                "the same raw id on the other server is another song")
        #expect(index["sub:song:z"] == nil, "an album that is not complete holds nothing")
        #expect(index.count == 3, "a book is no song holder: \(index)")
        #expect(ItemNamespace.songHolderNamespace("sub:album:A") == "sub:")
        #expect(ItemNamespace.songHolderNamespace("jf:playlist:P") == "jf:")
        #expect(ItemNamespace.songHolderNamespace("sub:song:x") == nil)
        #expect(ItemNamespace.songHolderNamespace("maerplaylist:1") == nil)
        #expect(ItemNamespace.isServerSong("jf:song:y") && ItemNamespace.isServerSong("sub:song:x"))
        #expect(!ItemNamespace.isServerSong("sub:album:A") && !ItemNamespace.isServerSong("rss:x:1"))
    }

    @Test("offline song: the song as a title of its own, cut from the album: duration, name, artist, one piece")
    func theSongIsCutFromItsAlbum() throws {
        let holder = Self.album("sub:album:A", songs: ["x", "y"])
        let detail = try #require(SongInDownload.detail(songId: "sub:song:y",
                                                        place: .init(downloadId: "sub:album:A", trackIndex: 1),
                                                        in: holder))
        #expect(detail.id == "sub:song:y")
        #expect(detail.media.duration == 101)
        #expect(detail.media.metadata?.title == "Titel y")
        #expect(detail.media.metadata?.authorName == "Beispielband")
        #expect(detail.media.tracks?.count == 1)
        #expect(detail.media.tracks?.first?.startOffset == 0 && detail.media.tracks?.first?.contentUrl == "y")
        #expect(SongInDownload.detail(songId: "sub:song:q", place: .init(downloadId: "sub:album:A", trackIndex: 7),
                                      in: holder) == nil, "a track the detail does not hold is no song")
    }

    // MARK: - The one question, on a real downloader

    @Test("offline song: player and card ask the same place, a song from the downloaded album is there and has its detail")
    func playerAndTileAgree() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("offline-song-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloads = directory.appendingPathComponent("Downloads", isDirectory: true)
        let albumId = "sub:album:A"
        let folder = downloads.appendingPathComponent(albumId, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 64).write(to: folder.appendingPathComponent("0.mp3"))
        try Data(repeating: 7, count: 64).write(to: folder.appendingPathComponent("1.mp3"))
        let database = MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path)
        let marks = try await KeyedRowStore<LibraryItemDetail>(connection: try database.connection(), table: .downloadMeta)
        _ = try await marks.replaceAll([albumId: Self.album(albumId, songs: ["x", "y"])])
        let manager = DownloadManager(documents: directory, database: database)
        await manager.ensureScanned()
        #expect(manager.downloadedItemIds == [albumId], "the precondition: the album is a complete download")

        #expect(manager.isDownloaded(itemId: "sub:song:y"), "the song of the album is here")
        #expect(!manager.isDownloaded(itemId: "sub:song:q"), "a song of no download is not")
        #expect(!manager.isDownloaded(itemId: "jf:song:y"), "the same raw id on the other server is not")
        #expect(!manager.isDeletableDownload(itemId: "sub:song:y"), "nothing of its own to delete")
        #expect(manager.downloadState(of: ["sub:song:y", "sub:song:x"]) == .init(anyHere: true, allHere: true),
                "a Mär list of the album's songs counts as here")
        let detail = try #require(manager.loadCachedDetail(forItemId: "sub:song:y"), "the player's start source")
        #expect(detail.media.tracks?.count == 1 && detail.media.duration == 101)
        #expect(manager.loadCachedDetail(forItemId: albumId)?.media.tracks?.count == 2, "the album's own stays")

        // Gone with the album: the index follows the set of downloads.
        manager.deleteDownload(itemId: albumId)
        #expect(!manager.isDownloaded(itemId: "sub:song:y"))
        #expect(manager.loadCachedDetail(forItemId: "sub:song:y") == nil)
    }

    @Test("offline song: the file of the song is the file of its piece in the album, as piece 0; under another server the song is not here", .ownStores)
    func theFileIsTheAlbumsTrack() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("offline-song-file-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let albumId = "sub:album:A"
        try await PlantedStores.plant([(id: albumId, songs: ["x", "y"])], in: directory)
        AppStorageKeys.subsonicServerURLValue = "https://one.example/rest"
        MusicServerStampBook.stamp(albumId, kind: .download)
        let manager = DownloadManager(documents: directory,
                                      database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path))
        await manager.ensureScanned()
        let whole = manager.localTrackMap(forItemId: albumId)
        #expect(Set(whole.keys) == [0, 1], "the precondition: both files of the album")
        let song = manager.localTrackMap(forItemId: "sub:song:y")
        #expect(song.keys.map { $0 } == [0] && song[0] == whole[1], "the song plays another file: \(song)")
        #expect(manager.localTrackMap(forItemId: "sub:song:q").isEmpty)
        #expect(manager.isDownloaded(itemId: "sub:song:y"))

        // Another server: the same numbers name other songs there.
        AppStorageKeys.subsonicServerURLValue = "https://two.example/rest"
        #expect(!manager.isDownloaded(itemId: "sub:song:y"), "a song of the former server counts as this server's")
        #expect(!manager.isDownloaded(itemId: albumId))
    }
}
#endif
