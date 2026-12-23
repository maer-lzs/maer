// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import os
@testable import Maer

/// The lists of a Subsonic server that sorts its music into folders and
/// answers no more than 500 entries at once: every list comes whole, each
/// entry once, in an order that stays from page to page, and a list of the
/// music holds nothing from the folder of the audiobooks. On the wire, over
/// the provider the pages ask.
@MainActor
@Suite(.serialized)
struct SubsonicFolderPagesTests {
    /// The stock of the server, per folder in its own order, and what it
    /// answers to a request.
    nonisolated struct Stock: Sendable {
        /// Folder id to the names of its albums; a song and an artist of
        /// the same name stand beside each album.
        var folders: [String: [String]]
        var ignoresOffset = false
        /// An album list that starts here is answered with an error.
        var failsAt: Int?
        /// The songs of this folder are answered with an error.
        var failsSongsOf: String?

        func answer(_ head: String) -> DownloadSilenceTests.Host.Reply {
            let target = head.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            let parts = URLComponents(string: target)
            var query: [String: String] = [:]
            for item in parts?.queryItems ?? [] { query[item.name] = item.value }
            let endpoint = parts?.path.split(separator: "/").last.map(String.init) ?? ""
            let names = query["musicFolderId"].map { folders[$0] ?? [] } ?? folders.keys.sorted().flatMap { folders[$0] ?? [] }
            func page(_ size: String, _ offset: String) -> [String] {
                let start = ignoresOffset ? 0 : Int(query[offset] ?? "0") ?? 0
                return Array(names.dropFirst(start).prefix(min(500, Int(query[size] ?? "10") ?? 10)))
            }
            func list(_ names: [String], _ kind: String) -> String {
                names.map { #"{"id":"\#(kind)-\#($0)","name":"\#($0)","title":"\#($0)"}"# }.joined(separator: ",")
            }
            let body: String
            switch endpoint {
            case "getAlbumList2.view" where failsAt != nil && Int(query["offset"] ?? "0") == failsAt:
                return Self.reply(#"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":0,"message":"broken"}}}"#)
            case "search3.view" where failsSongsOf != nil && query["musicFolderId"] == failsSongsOf:
                return Self.reply(#"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":0,"message":"broken"}}}"#)
            case "getAlbumList2.view": body = #""albumList2":{"album":[\#(list(page("size", "offset"), "al"))]}"#
            case "getSongsByGenre.view": body = #""songsByGenre":{"song":[\#(list(page("count", "offset"), "so"))]}"#
            case "search3.view": body = #""searchResult3":{"song":[\#(list(page("songCount", "songOffset"), "so"))]}"#
            case "getArtists.view": body = #""artists":{"index":[{"name":"A","artist":[\#(list(names, "ar"))]}]}"#
            case "getScanStatus.view": body = #""scanStatus":{"scanning":false,"count":\#(folders.values.map(\.count).reduce(0, +))}"#
            default: body = #""unasked":{}"#
            }
            return Self.reply(#"{"subsonic-response":{"status":"ok","version":"1.16.1",\#(body)}}"#)
        }

        private static func reply(_ json: String) -> DownloadSilenceTests.Host.Reply {
            .whole(head: "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(json.utf8.count)\r\nConnection: close\r\n\r\n",
                   body: Data(json.utf8))
        }
    }

    /// Takes the provider's history lines in place of the app's.
    private final class History: SyncHistoryStoring {
        var entries: [SyncHistoryEntry] = []
        var lastChecked: [String: Date] = [:]
        func append(_ entry: SyncHistoryEntry) { entries.append(entry) }
        func noteChecked(_ service: SyncHistoryEntry.Service, at date: Date) { lastChecked[service.rawValue] = date }
    }

    /// Runs `work` with a provider at a server with this stock. `asked`
    /// holds the request lines.
    private func with(_ stock: Stock, music: @autoclosure @escaping () -> [String],
                      _ work: (SubsonicProvider, OSAllocatedUnfairLock<[String]>) async throws -> Void) async throws {
        let asked = OSAllocatedUnfairLock<[String]>(initialState: [])
        let host = try DownloadSilenceTests.Host { head in
            asked.withLock { $0.append(head.split(separator: "\r\n").first.map(String.init) ?? "") }
            return stock.answer(head)
        }
        try await host.start()
        defer { host.stop() }
        let address = "http://127.0.0.1:\(host.port)/folders-\(UUID().uuidString.prefix(8))"
        let client = try #require(SubsonicClient(serverURL: address, username: "hoerer", password: "geheim-42"))
        let provider = SubsonicProvider(client: client, folders: { $0 == .music ? music() : [] })
        let history = History()
        provider.historyStore = history
        do {
            try await work(provider, asked)
        } catch {
            await provider.forgetSongCatalog()
            throw error
        }
        await provider.forgetSongCatalog()
    }

    /// `count` names with this letter in front, in order.
    private static func names(_ letter: String, _ count: Int) -> [String] {
        (0..<count).map { letter + String(format: "%04d", $0) }
    }

    /// A list paged to its end the way the pages do it: on by what came,
    /// over at a page shorter than asked.
    private func walk<Item>(_ size: Int, _ page: (Int) async throws -> MusicPage<Item>) async throws -> [Item] {
        var all: [Item] = []
        var offset = 0
        while true {
            let next = try await page(offset)
            all += next.items
            offset += next.received
            if next.received < size { return all }
        }
    }

    // MARK: A genre

    @Test("the songs of a genre from two folders: every one once, over all pages")
    func genreSongsAcrossFolders() async throws {
        let stock = Stock(folders: ["1": Self.names("a", 120), "2": Self.names("b", 90)])
        try await with(stock, music: ["1", "2"]) { provider, _ in
            let songs = try await walk(50) { try await provider.genreSongs(genre: "Jazz", offset: $0, size: 50) }
            #expect(songs.count == 210, "the pages gave \(songs.count) of 210 songs")
            #expect(Set(songs.map(\.id)).count == 210, "only \(Set(songs.map(\.id)).count) of 210 songs are there")
        }
    }

    @Test("the albums of a genre from two folders: every one once, over all pages")
    func genreAlbumsAcrossFolders() async throws {
        let stock = Stock(folders: ["1": Self.names("a", 230), "2": Self.names("b", 40)])
        try await with(stock, music: ["1", "2"]) { provider, _ in
            let albums = try await walk(100) { try await provider.genreAlbums(genre: "Jazz", offset: $0, size: 100) }
            #expect(albums.count == 270 && Set(albums.map(\.id)).count == 270,
                    "\(albums.count) entries, \(Set(albums.map(\.id)).count) of 270 albums")
        }
    }

    @Test("a genre in one folder is asked as it is paged, one request a page")
    func genreInOneFolder() async throws {
        let stock = Stock(folders: ["1": Self.names("a", 120), "2": Self.names("b", 90)])
        try await with(stock, music: ["1"]) { provider, asked in
            let songs = try await walk(50) { try await provider.genreSongs(genre: "Jazz", offset: $0, size: 50) }
            #expect(songs.map(\.id) == Self.names("a", 120).map { "sub:song:so-\($0)" })
            #expect(asked.withLock { $0.count } == 3)
        }
    }

    // MARK: The album grid

    @Test("the album grid over two folders passes 500: all of them, each once, in the order of the names")
    func theGridPassesTheLimit() async throws {
        let stock = Stock(folders: ["1": Self.names("a", 620), "2": Self.names("b", 40)])
        try await with(stock, music: ["1", "2"]) { provider, _ in
            let albums = try await walk(100) { try await provider.albumPage(sort: .nameAZ, offset: $0, size: 100) }
            #expect(albums.count == 660, "the grid ends at \(albums.count) of 660 albums")
            #expect(albums.map(\.title) == Self.names("a", 620) + Self.names("b", 40), "the order breaks")
        }
    }

    /// The place of an album on a page read before may not move when the
    /// next page is read from a longer start of the lists, and an album
    /// with an article does not hold back the ones behind it.
    @Test("a server that sorts without the article: no album twice and none missing from page to page")
    func theServersOrderStays() async throws {
        let withArticle = Self.names("a", 60).enumerated().map { $0.offset.isMultiple(of: 7) ? "The " + $0.element : $0.element }
        let stock = Stock(folders: ["1": withArticle, "2": Self.names("b", 60)])
        try await with(stock, music: ["1", "2"]) { provider, _ in
            let albums = try await walk(20) { try await provider.albumPage(sort: .nameAZ, offset: $0, size: 20) }
            #expect(albums.count == 120 && Set(albums.map(\.id)).count == 120,
                    "\(albums.count) entries, \(Set(albums.map(\.id)).count) of 120 albums")
            #expect(albums.map(\.title) == withArticle + Self.names("b", 60), "the order breaks")
        }
    }

    @Test("an album two folders hold stands once")
    func anAlbumInTwoFoldersStandsOnce() async throws {
        let stock = Stock(folders: ["1": ["a", "b", "c"], "2": ["b", "d"]])
        try await with(stock, music: ["1", "2"]) { provider, _ in
            let albums = try await walk(2) { try await provider.albumPage(sort: .nameAZ, offset: $0, size: 2) }
            #expect(albums.map(\.title) == ["a", "b", "c", "d"], "\(albums.map(\.title))")
        }
    }

    // MARK: The audiobook shelf

    @Test("a shelf of more than 500 albums comes whole")
    func theShelfIsWhole() async throws {
        let stock = Stock(folders: ["1": Self.names("a", 1100)])
        try await with(stock, music: []) { provider, _ in
            let books = try await provider.fetchLibraryItems(libraryId: "1")
            #expect(books.map(\.title) == Self.names("a", 1100), "the shelf holds \(books.count) of 1100 books")
        }
    }

    @Test("a shelf whose second answer fails is a failure, not the first 500")
    func aBrokenShelfIsAFailure() async throws {
        let stock = Stock(folders: ["1": Self.names("a", 1100)], failsAt: 500)
        try await with(stock, music: []) { provider, _ in
            await #expect(throws: SubsonicClient.SubsonicError.self) { _ = try await provider.fetchLibraryItems(libraryId: "1") }
        }
    }

    @Test("a small shelf costs one request, and a server that ignores the offset ends it")
    func theShelfEnds() async throws {
        try await with(Stock(folders: ["1": Self.names("a", 12)]), music: []) { provider, asked in
            let count = try await provider.fetchLibraryItems(libraryId: "1").count
            #expect(count == 12)
            #expect(asked.withLock { $0.count } == 1)
        }
        try await with(Stock(folders: ["1": Self.names("a", 900)], ignoresOffset: true), music: []) { provider, _ in
            let count = try await provider.fetchLibraryItems(libraryId: "1").count
            #expect(count == 500)
        }
    }

    // MARK: Music beside audiobooks

    @Test("songs and artists of the music hold nothing from the folder of the audiobooks")
    func songsAndArtistsStayInTheirFolder() async throws {
        let stock = Stock(folders: ["books": Self.names("chapter", 5), "music": Self.names("song", 5)])
        try await with(stock, music: ["music"]) { provider, _ in
            let songs = try await provider.songPage(offset: 0, size: 50, sort: .nameAZ)
            #expect(songs.map(\.item.title) == Self.names("song", 5), "\(songs.map(\.item.title))")
            let artists = try await provider.allArtists()
            #expect(artists.map(\.name) == Self.names("song", 5), "\(artists.map(\.name))")
        }
    }

    @Test("without folders songs and artists are the whole server's, and no request names a folder")
    func withoutFoldersTheWholeServer() async throws {
        let stock = Stock(folders: ["1": Self.names("a", 5), "2": Self.names("b", 5)])
        try await with(stock, music: []) { provider, asked in
            let songs = try await provider.songPage(offset: 0, size: 50, sort: .nameAZ).count
            let artists = try await provider.allArtists().count
            #expect(songs == 10)
            #expect(artists == 10)
            #expect(asked.withLock { $0.allSatisfy { !$0.contains("musicFolderId") } })
        }
    }

    @Test("a kept song list of the whole server is no answer for a folder, and one kept in the old form is the whole server's")
    func aKeptListNamesItsFolders() throws {
        let old = #"{"entries":[],"wholeAt":100,"serverCount":3}"#
        let kept = try JSONDecoder().decode(SongCatalog.self, from: Data(old.utf8))
        #expect(SongCatalogRule.fits(kept, folders: []))
        #expect(!SongCatalogRule.fits(kept, folders: ["music"]))
        var scoped = kept
        scoped.folders = ["music"]
        #expect(SongCatalogRule.fits(scoped, folders: ["music"]) && !SongCatalogRule.fits(scoped, folders: []))
        #expect(SongCatalogRule.adding([], to: scoped, count: 9, lastScan: nil).shortOfCount == nil,
                "a list of one folder was measured against the whole server")
        #expect(SongCatalogRule.adding([], to: kept, count: 9, lastScan: nil).shortOfCount == true)
    }

    @Test("the kept song list of other folders is no answer when the load fails; one of these folders is", .ownStores)
    func aKeptListOfOtherFoldersDoesNotComeBack() async throws {
        let stock = Stock(folders: ["books": Self.names("chapter", 5), "music": Self.names("song", 5)], failsSongsOf: "music")
        var folders: [String] = []
        try await with(stock, music: folders) { provider, _ in
            let whole = try await provider.songPage(offset: 0, size: 50, sort: .nameAZ).count
            #expect(whole == 10, "the precondition: the whole server's list is kept")
            folders = ["music"]
            await #expect(throws: SubsonicClient.SubsonicError.self, "the chapters stand among the songs again") {
                _ = try await provider.songPage(offset: 0, size: 50, sort: .nameAZ)
            }
            folders = []
            let again = try await provider.songPage(offset: 0, size: 50, sort: .nameAZ).count
            #expect(again == 10, "the list of these folders went")
        }
    }

    @Test("the whole song list ends at a server that ignores the offset", .ownStores, .timeLimit(.minutes(1)))
    func theSongListEnds() async throws {
        try await with(Stock(folders: ["1": Self.names("a", 900)], ignoresOffset: true), music: ["1"]) { provider, _ in
            let count = try await provider.songPage(offset: 0, size: 2000, sort: .nameAZ).count
            #expect(count == 500)
        }
    }

    @Test("a folder whose first page another folder holds as well is read to its end", .ownStores)
    func aFolderWithKnownSongsIsReadOn() async throws {
        let stock = Stock(folders: ["1": Self.names("a", 500), "2": Self.names("a", 500) + Self.names("b", 10)])
        try await with(stock, music: ["1", "2"]) { provider, _ in
            let count = try await provider.songPage(offset: 0, size: 2000, sort: .nameAZ).count
            #expect(count == 510, "the second folder ends at songs the first one holds")
        }
    }

    // MARK: The genre page

    @Test("a genre page goes on to its last album")
    func theGenrePageLoadsOn() async throws {
        let provider = MusicUnionTests.Stand(prefix: "sub:", titles: [])
        provider.genreAlbumList = Self.names("a", 250).map { MusicUnionTests.Stand.item("sub:album:\($0)", $0) }
        var list = PagedList<LibraryItem>()
        for _ in 0..<5 where !list.ended {
            list = try await MusicGenreDetailPage.moreAlbums(of: "Jazz", behind: list, from: provider)
        }
        #expect(list.items.map(\.title) == Self.names("a", 250), "the page ends at \(list.items.count) of 250 albums")
        #expect(list.ended)
    }

    @Test("the last album on the genre page loads the next ones", .needsTheSources)
    func theLastAlbumLoadsOn() throws {
        let page = try FetchAnswerTests.squeezedSource("Sources/Views/Music/MusicLibraryPages.swift")
        #expect(page.contains("if album.id == albums.last?.id { Task { await loadMoreAlbums() } }"),
                "the albums of a genre end at their first page")
    }

    @Test("a paged list ends by what came, not by what stayed, and at a page with nothing new")
    func aPagedListEndsByWhatCame() {
        func items(_ names: [String]) -> [LibraryItem] { names.map { MusicUnionTests.Stand.item($0, $0) } }
        var list = PagedList<LibraryItem>()
        list.take(MusicPage(items: items(["a"]), received: 2), asked: 2)
        #expect(!list.ended && list.received == 2, "a page that lost an entry ended the list")
        list.take(MusicPage(items(["a", "b"])), asked: 2)
        #expect(list.items.map(\.id) == ["a", "b"] && !list.ended)
        list.take(MusicPage(items(["a", "b"])), asked: 2)
        #expect(list.ended && list.items.count == 2, "a server that ignores the offset never ends the list")
    }
}
#endif
