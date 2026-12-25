// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Network
import os
@testable import Maer

/// A song counts once per run on its music server, however often its detail
/// is read meanwhile, and a place the server did not take is not reported
/// as written. The cases drive a real provider over a server on the
/// loopback.
@MainActor
@Suite(.serialized)
struct ScrobbleKeepTests {
    /// Answers an album of two songs, a playlist of the same ones and what a
    /// player writes; it can refuse the bookmarks or know none.
    /// Unchecked because one lock guards what the handler and the case share.
    nonisolated final class MusicHost: @unchecked Sendable {
        private let listener: NWListener
        private let taken = OpenConnections()
        private let lock = NSLock()
        private var seen: [(name: String, query: [String: String])] = []
        private var refusing: Set<String> = []
        private var order = ["s1", "s2"]
        private(set) var port: UInt16 = 0
        init() throws { listener = try LoopbackListener.make() }

        /// The ids a call named, in order.
        func calls(_ name: String) -> [String] { lock.withLock { seen.filter { $0.name == name }.map { $0.query["id"] ?? "" } } }
        func positions() -> [String] { lock.withLock { seen.filter { $0.name == "createBookmark" }.map { "\($0.query["id"] ?? "")@\($0.query["position"] ?? "")" } } }
        /// These calls are answered 503 from now on.
        func refuse(_ names: Set<String>) { lock.withLock { refusing = names } }
        func setOrder(_ ids: [String]) { lock.withLock { order = ids } }

        func start() async throws {
            listener.newConnectionHandler = { [self] connection in
                taken.hold(connection)
                connection.start(queue: .global())
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [self] data, _, _, _ in
                    let target = String(decoding: data ?? Data(), as: UTF8.self).split(separator: " ").dropFirst().first.map(String.init) ?? ""
                    let parts = URLComponents(string: target)
                    let path = parts?.path ?? ""
                    let name = path.contains("/PlayedItems/") ? "played" : path.split(separator: "/").last.map { $0.replacingOccurrences(of: ".view", with: "") } ?? ""
                    var query = Dictionary((parts?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
                    if name == "played" { query["id"] = path.split(separator: "/").last.map(String.init) }
                    let (refused, songs) = lock.withLock { () -> (Bool, [String]) in
                        seen.append((name, query))
                        return (refusing.contains(name), order)
                    }
                    let body = Self.body(name, songs: songs)
                    let answer = "HTTP/1.1 \(refused ? "503 Service Unavailable" : "200 OK")\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                    connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
                }
            }
            port = try await withCheckedThrowingContinuation { continuation in
                let once = OSAllocatedUnfairLock(initialState: false)
                listener.stateUpdateHandler = { [listener] state in
                    let first = once.withLock { done in
                        let was = done
                        if case .ready = state { done = true } else if case .failed = state { done = true }
                        return !was && done
                    }
                    if first, case .ready = state { continuation.resume(returning: listener.port?.rawValue ?? 0) }
                    if first, case .failed(let error) = state { continuation.resume(throwing: error) }
                }
                listener.start(queue: .global())
            }
        }
        func stop() {
            listener.cancel()
            taken.end()
        }

        private static func body(_ name: String, songs: [String]) -> String {
            let list = songs.map { #"{"id":"\#($0)","title":"\#($0)","duration":200}"# }.joined(separator: ",")
            let inner: String
            switch name {
            case "getAlbum": inner = #","album":{"id":"a","name":"Album","song":[\#(list)]}"#
            case "getPlaylist": inner = #","playlist":{"id":"p","name":"List","entry":[\#(list)]}"#
            default: inner = ""
            }
            return #"{"subsonic-response":{"status":"ok","version":"1.16.1"\#(inner)}}"#
        }
    }

    private static let album = "sub:album:a"

    private static func provider() async throws -> (SubsonicProvider, MusicHost) {
        let host = try MusicHost()
        try await host.start()
        let client = try #require(SubsonicClient(serverURL: "http://127.0.0.1:\(host.port)", username: "u", password: "p"))
        let provider = SubsonicProvider(client: client)
        provider.takeAccount(server: "http://127.0.0.1:\(host.port)", user: "u")
        return (provider, host)
    }

    private static func write(_ provider: SubsonicProvider, at time: Double, id: String = album) async throws {
        try await provider.updateProgress(itemId: id, currentTime: time, duration: 400, isFinished: false)
    }

    @Test("the running song counts once, though its detail is read at every return to the app and on its page")
    func aReadOfTheDetailCountsNothing() async throws {
        let (provider, host) = try await Self.provider()
        defer { host.stop() }
        _ = try await provider.fetchItemDetail(itemId: Self.album)
        provider.notePlaybackStarted(itemId: Self.album)
        for time in [10.0, 40, 70, 12] {
            try await Self.write(provider, at: time)
            _ = try await provider.fetchItemDetail(itemId: Self.album)
        }
        #expect(host.calls("scrobble") == ["s1"], "\(host.calls("scrobble"))")
        try await Self.write(provider, at: 230)
        #expect(host.calls("scrobble") == ["s1", "s2"], "the next song no longer counts")
    }

    @Test("a song that runs again counts again: after its end, and after a new start of its title")
    func aNewRunCounts() async throws {
        let (provider, host) = try await Self.provider()
        defer { host.stop() }
        _ = try await provider.fetchItemDetail(itemId: Self.album)
        try await Self.write(provider, at: 230)
        try await Self.write(provider, at: 400)
        try await Self.write(provider, at: 205)
        #expect(host.calls("scrobble") == ["s2", "s2"], "the repeated song: \(host.calls("scrobble"))")
        try await Self.write(provider, at: 240)
        provider.notePlaybackStarted(itemId: Self.album)
        try await Self.write(provider, at: 210)
        #expect(host.calls("scrobble") == ["s2", "s2", "s2"], "the title started anew")
    }

    @Test("the rule: which call begins another run of the same song")
    func theRuleOfARun() {
        #expect(!ScrobbleTurn.runsAgain(offset: 20, reached: 60, length: 200, startedAnew: false), "back inside the first half")
        #expect(!ScrobbleTurn.runsAgain(offset: 90, reached: 190, length: 200, startedAnew: false), "back into the middle")
        #expect(ScrobbleTurn.runsAgain(offset: 30, reached: 200, length: 200, startedAnew: false))
        #expect(!ScrobbleTurn.runsAgain(offset: 120, reached: 60, length: 200, startedAnew: true), "taken up again in the middle")
        #expect(ScrobbleTurn.runsAgain(offset: 0, reached: 60, length: 200, startedAnew: true))
    }

    @Test("a run counted at its very beginning is the one the start names")
    func theStartNamesTheCountedRun() async {
        let book = ScrobbleBook()
        var sent: [String] = []
        let song: ScrobbleTurn.Song = ("song-1", 0)
        _ = await book.count(song, offset: 0, length: 200, in: "album", send: { sent.append($0) })
        book.starts("album", songs: [song])
        _ = await book.count(song, offset: 30, length: 200, in: "album", send: { sent.append($0) })
        #expect(sent == ["song-1"])
    }

    // MARK: What plays keeps its songs

    @Test("a reload of the settings for the same account ends no saving; another account starts anew")
    func aSettingEndsNoSaving() async throws {
        let (provider, host) = try await Self.provider()
        defer { host.stop() }
        let server = "http://127.0.0.1:\(host.port)"
        _ = try await provider.fetchItemDetail(itemId: Self.album)
        provider.notePlaybackStarted(itemId: Self.album)
        try await Self.write(provider, at: 10)
        // What a switch in the settings does to the lists the pages show.
        provider._testForgetShownSongs()
        provider.takeAccount(server: server, user: "u")
        try await Self.write(provider, at: 40)
        #expect(host.positions() == ["s1@10000", "s1@40000"], "the running title is no longer saved: \(host.positions())")
        #expect(host.calls("scrobble") == ["s1"])
        #expect(host.calls("getAlbum").count == 1, "the place needed the songs again")
    }

    @Test("a song taken out of the running playlist moves no place: the player goes on with the list it loaded")
    func aRemovedSongMovesNoPlace() async throws {
        let (provider, host) = try await Self.provider()
        defer { host.stop() }
        let id = "sub:playlist:p"
        _ = try await provider.fetchItemDetail(itemId: id)
        provider.notePlaybackStarted(itemId: id)
        try await provider.removeSongs(at: [0], fromPlaylistItemId: id)
        host.setOrder(["s2"])
        _ = try await provider.fetchItemDetail(itemId: id)
        try await Self.write(provider, at: 230, id: id)
        #expect(host.positions() == ["s2@30000"], "\(host.positions())")
    }

    @Test("a reload of the settings asks the account, not only the lists", .needsTheSources)
    func theReloadAsksTheAccount() throws {
        for (file, prefix) in [("SubsonicProvider", "subsonic"), ("JellyfinProvider", "jellyfin")] {
            let source = try FetchAnswerTests.squeezedSource("Sources/Providers/\(file).swift")
            let reload = try #require(source.range(of: "func reloadConfig() {"))
            #expect(source[reload.upperBound...].prefix(3_000)
                .contains("takeAccount(server: AppStorageKeys.\(prefix)ServerURLValue, user: AppStorageKeys.\(prefix)UsernameValue)"), "\(file)")
        }
        let book = ScrobbleBook()
        book.take(account: ScrobbleBook.account(server: "https://a.test", user: "u"))
        book.starts("x", songs: [("s", 0)])
        book.take(account: ScrobbleBook.account(server: "https://a.test", user: "u"))
        #expect(book.songs(of: "x", learned: nil)?.count == 1)
        book.take(account: ScrobbleBook.account(server: "https://a.test", user: "v"))
        #expect(book.songs(of: "x", learned: nil) == nil, "another account finds the songs of the one before")
    }

    // MARK: A place the server did not take

    @Test("a bookmark the server refused is not reported as written")
    func aRefusedBookmarkThrows() async throws {
        let (provider, host) = try await Self.provider()
        defer { host.stop() }
        _ = try await provider.fetchItemDetail(itemId: Self.album)
        host.refuse(["createBookmark"])
        await #expect(throws: (any Error).self) { try await Self.write(provider, at: 40) }
        host.refuse([])
        try await Self.write(provider, at: 50)
        #expect(host.positions().last == "s1@50000")
    }

    @Test("while the bookmarks do not read the place is owed; a server without bookmarks owes none")
    func unreadBookmarksOweThePlace() async throws {
        let (provider, host) = try await Self.provider()
        defer { host.stop() }
        host.refuse(["getBookmarks"])
        _ = try await provider.fetchItemDetail(itemId: Self.album)
        await #expect(throws: (any Error).self) { try await Self.write(provider, at: 40) }
        #expect(host.positions().isEmpty, "written over bookmarks nobody read")
        #expect(SubsonicProvider.bookmarkFailure(SubsonicClient.SubsonicError.api(code: 0, message: nil)) == .generalError)
        #expect(SubsonicProvider.bookmarkFailure(SubsonicClient.SubsonicError.api(code: 70, message: nil)) == .refused)
        #expect(SubsonicProvider.bookmarkFailure(SubsonicClient.SubsonicError.http(404)) == .refused)
        #expect(SubsonicProvider.bookmarkFailure(SubsonicClient.SubsonicError.api(code: 40, message: nil)) == .saysNothing, "a refused sign-in says nothing about them")
        #expect(SubsonicProvider.bookmarkFailure(SubsonicClient.SubsonicError.http(503)) == .saysNothing)
        #expect(SubsonicProvider.bookmarkFailure(SubsonicClient.SubsonicError.network) == .saysNothing)
        #expect(SubsonicProvider.bookmarkFailure(CancellationError()) == .takenBack)
    }

    @Test("a stand out of the queue whose title nobody asked for finds its song, and counts no play")
    func aLateStandFindsItsSong() async throws {
        let (provider, host) = try await Self.provider()
        defer { host.stop() }
        try await Self.write(provider, at: 230)
        #expect(host.positions() == ["s2@30000"], "\(host.positions())")
        #expect(host.calls("scrobble").isEmpty)
    }

    /// A list changed at the server since the download plays as it was
    /// downloaded, so its order there says nothing about the running song.
    @Test("a downloaded title counts the song it plays, in the order of the download, without a question to the server")
    func aDownloadedTitleKeepsItsOrder() {
        let downloaded: [ScrobbleTurn.Song] = [("s1", 0), ("s2", 200)], atTheServer: [ScrobbleTurn.Song] = [("s2", 0), ("s1", 200)]
        let book = ScrobbleBook(kept: { $0 == "downloaded" ? downloaded : nil })
        #expect(book.songs(of: "downloaded", learned: nil)?.map(\.id) == ["s1", "s2"], "the songs on this device are not asked")
        let shown = ScrobbleBook(kept: { $0 == "downloaded" ? downloaded : nil })
        shown.starts("downloaded", songs: atTheServer)
        #expect(shown.songs(of: "downloaded", learned: atTheServer)?.map(\.id) == ["s1", "s2"], "the order of the server counts")
        #expect(shown.songs(of: "streamed", learned: atTheServer)?.map(\.id) == ["s2", "s1"])
    }

    private static let jellyfinSongs = #"{"Items":[{"Id":"s1","Name":"s1","RunTimeTicks":2000000000},{"Id":"s2","Name":"s2","RunTimeTicks":2000000000}],"TotalRecordCount":2}"#

    /// The songs whose play reached the Jellyfin server, in order.
    private static func played(_ stand: JellyfinStand) -> [String] {
        stand.server.requests.filter { $0.method == "POST" && $0.path.contains("/PlayedItems/") }
            .compactMap { $0.path.split(separator: "/").last.map(String.init) }
    }

    /// A downloaded title starts from what the device keeps, so after a start
    /// of the app nobody asked Jellyfin for its songs.
    @Test("Jellyfin counts the songs of a title whose songs this run never read, once each, and asks for them once",
          arguments: ["jf:album:a", "jf:playlist:a"])
    func aDownloadedTitleCounts(id: String) async throws {
        let stand = try await JellyfinStand.start(["/Users/u/Items": Self.jellyfinSongs, "/Playlists/a/Items": Self.jellyfinSongs])
        defer { stand.stop() }
        stand.provider.notePlaybackStarted(itemId: id)
        for time in [10.0, 40, 70, 230, 260] {
            try await stand.provider.updateProgress(itemId: id, currentTime: time, duration: 400, isFinished: false)
        }
        #expect(Self.played(stand) == ["s1", "s2"], "\(Self.played(stand))")
        #expect(stand.server.requests.filter { $0.method == "GET" }.count == 1, "the songs are asked for again")
    }

    @Test("a single downloaded song counts without a question: its id names it")
    func aSingleSongCounts() async throws {
        let stand = try await JellyfinStand.start()
        defer { stand.stop() }
        for time in [5.0, 60] {
            try await stand.provider.updateProgress(itemId: "jf:song:s7", currentTime: time, duration: 200, isFinished: false)
        }
        #expect(Self.played(stand) == ["s7"], "\(Self.played(stand))")
        #expect(stand.server.requests.allSatisfy { $0.method == "POST" })
    }

    @Test("a play Jellyfin cannot count now holds nothing up: the next call asks again, and a refused one waits nowhere")
    func anUncountedPlayHoldsNothingUp() async throws {
        let stand = try await JellyfinStand.start(["/Users/u/Items": Self.jellyfinSongs])
        defer { stand.stop() }
        func write(_ time: Double) async throws {
            try await stand.provider.updateProgress(itemId: "jf:album:a", currentTime: time, duration: 400, isFinished: false)
        }
        stand.block("/Users/u/Items")
        try await write(10)
        #expect(Self.played(stand).isEmpty)
        stand.block("/Users/u/Items", false)
        stand.block("/Users/u/PlayedItems/s1")
        try await write(40)
        #expect(Self.played(stand) == ["s1"], "the songs answer now, and the play does not go out")
        try await write(230)
        #expect(Self.played(stand) == ["s1", "s2"], "the refused one keeps the next song back")
    }

    /// The player over a source whose writes fail after one landed: what
    /// the source still holds is this device's own old place.
    @Test("after a failed place the player does not jump back to the one before, nor after a jump back", .needsAudio, arguments: [40.0, 12.0])
    func noJumpToTheOldPlace(goesOnTo place: Double) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "bookmarked-\(UUID().uuidString)"
        let source = BookmarkedSource(file: file.path)
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await source.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        await model.seek(to: 25)
        #expect(source.position == 25, "the precondition: the place landed")
        source.refuses = true
        await model.seek(to: place)
        #expect(SyncQueue.shared.pendingUpdate(itemId: id)?.currentTime == place, "the refused place waits nowhere")
        await model.reconcileWithServer()
        #expect(model.currentTime == place, "the player jumped to \(model.currentTime)")
        model.stop()
        await SyncQueue.shared.remove(itemId: id, ifStill: SyncQueue.shared.pendingUpdate(itemId: id))
        ListeningStore.clearBackup(id)
        ListeningStore.forgetUserDeleted(id)
    }

    /// A music source that keeps a place without being a progress server.
    final class BookmarkedSource: AudioProvider {
        let file: String
        var position = 5.0
        var lastUpdate = Date().timeIntervalSince1970 * 1000 - 600_000
        var refuses = false
        init(file: String) { self.file = file }
        var providerId: String { "bookmarked" }
        var keepsMarksOnDevice: Bool { false }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            LibraryItemDetail(
                id: itemId,
                media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: [
                    ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: file, metadata: nil),
                ]),
                userMediaProgress: MediaProgress(currentTime: position, duration: 60, progress: nil,
                                                 isFinished: false, lastUpdate: lastUpdate))
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { URL(fileURLWithPath: contentPath) }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            if refuses { throw SubsonicClient.SubsonicError.network }
            position = currentTime
            lastUpdate = Date().timeIntervalSince1970 * 1000
        }
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }
}
#endif
