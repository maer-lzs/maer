// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The download of a server playlist goes when its server names the list as
/// empty, and on no other answer.
@MainActor
struct EmptiedPlaylistTests {
    nonisolated enum Server: CaseIterable { case subsonic, jellyfin }

    /// What a server says about the one playlist.
    nonisolated enum Answer: CaseIterable {
        case empty, refused, unreadable, countedWithoutTitles, uncounted, titlesWithoutAnId
    }

    private struct Stand {
        let provider: any AudioProvider
        let list: String
        let album: String
        let song: String
        let say: (Answer) -> Void
        let stop: () -> Void
    }

    private static func stand(_ server: Server) async throws -> Stand {
        switch server {
        case .subsonic:
            let stand = try await SubsonicStand.start()
            return Stand(provider: stand.provider, list: "sub:playlist:p", album: "sub:album:al", song: "sub:song:b", say: { answer in
                stand.refuse("getPlaylist", answer == .refused)
                let json = switch answer {
                case .empty, .refused: #""playlist": {"id": "p", "name": "P", "songCount": 0}"#
                case .unreadable: #""playlist": 7"#
                case .countedWithoutTitles: #""playlist": {"id": "p", "name": "P", "songCount": 2}"#
                case .uncounted: #""playlist": {"id": "p", "name": "P"}"#
                case .titlesWithoutAnId: #""playlist": {"id": "p", "name": "P", "songCount": 0, "entry": [{"title": "A"}]}"#
                }
                stand.answer("getPlaylist", json)
            }, stop: { stand.stop() })
        case .jellyfin:
            let path = "/Playlists/p/Items"
            let stand = try await JellyfinStand.start()
            return Stand(provider: stand.provider, list: "jf:playlist:p", album: "jf:album:al", song: "jf:song:b", say: { answer in
                stand.block(path, answer == .refused)
                let json = switch answer {
                case .empty, .refused: #"{"Items": [], "TotalRecordCount": 0}"#
                case .unreadable: #"{"Items": 7}"#
                case .countedWithoutTitles: #"{"Items": [], "TotalRecordCount": 2}"#
                case .uncounted: "{}"
                case .titlesWithoutAnId: #"{"Items": [{"Name": "A"}], "TotalRecordCount": 0}"#
                }
                stand.answer(path, json)
            }, stop: { stand.stop() })
        }
    }

    /// Finished downloads on a disk of the test's own.
    private static func downloads(_ items: [(id: String, songs: [String])]) async throws -> (manager: DownloadManager, directory: URL) {
        let directory = try PlantedStores.temporaryDirectory("emptied-playlist")
        try await PlantedStores.plant(items, in: directory)
        let manager = DownloadManager(documents: directory,
                                      database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path))
        await manager.ensureScanned()
        return (manager, directory)
    }

    /// The refresh of the open page: only an answer reaches the download.
    private static func refresh(_ itemId: String, from provider: any AudioProvider, in manager: DownloadManager) async -> Bool {
        let accounts = DownloadManager.Accounts()
        do {
            return manager.deleteEmptied(try await provider.fetchItemDetail(itemId: itemId), askedAs: accounts)
        } catch {
            return false
        }
    }

    @Test("a playlist its server names as empty loses its download; what lies here as an album of its own stays",
          .ownStores, arguments: Server.allCases)
    func anEmptyListLosesItsDownload(_ server: Server) async throws {
        let stand = try await Self.stand(server)
        defer { stand.stop() }
        let home = try await Self.downloads([(id: stand.list, songs: ["a", "b"]), (id: stand.album, songs: ["b"])])
        defer { try? FileManager.default.removeItem(at: home.directory) }
        #expect(home.manager.downloadedItemIds == [stand.list, stand.album], "the precondition: both are here")

        stand.say(.empty)
        #expect(await Self.refresh(stand.list, from: stand.provider, in: home.manager), "the page is not told that the download went")
        #expect(home.manager.downloadedItemIds == [stand.album], "the emptied list stays, or the album went with it")
        #expect(home.manager.loadCachedDetail(forItemId: stand.list) == nil)
        let folder = home.directory.appendingPathComponent("Downloads/\(stand.list)")
        #expect(!FileManager.default.fileExists(atPath: folder.path), "its files stay")
        #expect(home.manager.isDownloaded(itemId: stand.song), "the song of the album is gone")
        #expect(home.manager.localTrackMap(forItemId: stand.album).count == 1)
        await home.manager.awaitPendingWrites()
    }

    @Test("an error, an unreadable answer and a broken one leave the download of a playlist",
          .ownStores, arguments: Server.allCases, Answer.allCases.filter { $0 != .empty })
    func noOtherAnswerDeletes(_ server: Server, _ answer: Answer) async throws {
        let stand = try await Self.stand(server)
        defer { stand.stop() }
        let home = try await Self.downloads([(id: stand.list, songs: ["a", "b"])])
        defer { try? FileManager.default.removeItem(at: home.directory) }

        stand.say(answer)
        #expect(await !Self.refresh(stand.list, from: stand.provider, in: home.manager))
        #expect(home.manager.localTrackMap(forItemId: stand.list).count == 2, "the download went on the answer \(answer)")

        // The same list, named as empty: the answer decided, not the stand.
        stand.say(.empty)
        #expect(await Self.refresh(stand.list, from: stand.provider, in: home.manager))
        await home.manager.awaitPendingWrites()
    }

    @Test("an album that answers without songs keeps its download", .ownStores)
    func anAlbumKeepsItsDownload() async throws {
        let stand = try await SubsonicStand.start(["getAlbum": #""album": {"id": "al", "name": "A", "songCount": 0}"#])
        defer { stand.stop() }
        let home = try await Self.downloads([(id: "sub:album:al", songs: ["a"])])
        defer { try? FileManager.default.removeItem(at: home.directory) }
        #expect(await !Self.refresh("sub:album:al", from: stand.provider, in: home.manager))
        #expect(home.manager.downloadedItemIds == ["sub:album:al"])
    }

    @Test("the empty answer of an account that was left, or of another server, deletes nothing", .ownStores)
    func onlyItsOwnServerDeletes() async throws {
        let list = "sub:playlist:p"
        AppStorageKeys.subsonicServerURLValue = "https://one.example/rest"
        AppStorageKeys.subsonicUsernameValue = "anna"
        MusicServerStampBook.stamp(list, kind: .download)
        let home = try await Self.downloads([(id: list, songs: ["a"])])
        defer { try? FileManager.default.removeItem(at: home.directory) }
        var empty = PlantedStores.detail(list, songs: [])
        empty.namesNoTitles = true

        let asked = DownloadManager.Accounts()
        AppStorageKeys.subsonicUsernameValue = "bert"
        #expect(!home.manager.deleteEmptied(empty, askedAs: asked), "the answer to the former account deleted")

        AppStorageKeys.subsonicServerURLValue = "https://two.example/rest"
        #expect(!home.manager.deleteEmptied(empty, askedAs: DownloadManager.Accounts()), "the list of another server under the same id deleted")
        #expect(home.manager.isDeletableDownload(itemId: list))

        AppStorageKeys.subsonicServerURLValue = "https://one.example/rest"
        #expect(home.manager.deleteEmptied(empty, askedAs: DownloadManager.Accounts()), "its own server does not delete")
        await home.manager.awaitPendingWrites()
    }
}
#endif
