// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A download waits for minutes: for the details, for each track, for the
/// covers. It belongs to the account signed in when it began, and when that
/// account is left meanwhile it ends. A change of the account is stored
/// before the leaving of the server (`ServerLeaving`) cancels, so the cases
/// of a change do not call it; a sign out stores nothing and only leaves.
@MainActor
@Suite(.ownStores)
struct DownloadAccountTests {
    @MainActor
    private struct Home {
        let folder: OwnFolder
        let downloader: FileDownloader
        let manager: DownloadManager
        let server: LoopbackServer

        init() async throws {
            let own = try #require(OwnStores.current)
            let audio = TrackSample.audioBytes(4_000)
            server = try await LoopbackServer.start { _ in .answer(.file(audio, type: "audio/mpeg")) }
            folder = try OwnFolder()
            downloader = FileDownloader(identifier: "own-\(UUID().uuidString)", defaults: own.defaults)
            manager = DownloadManager(documents: folder.url, database: folder.database(), downloader: downloader)
            await manager.ensureScanned()
        }

        func end() {
            server.stop()
            downloader.testEndSession()
            folder.remove()
        }

        func book(_ id: String, tracks: Int = 1) -> LibraryItemDetail {
            LibraryItemDetail(
                id: id,
                media: LibraryItemMedia(metadata: nil, duration: Double(tracks), chapters: nil, tracks: (0..<tracks).map {
                    ABSAudioTrack(index: $0, startOffset: Double($0), duration: 1, contentUrl: server.url("/\($0).mp3").absoluteString, metadata: nil)
                }),
                userMediaProgress: nil)
        }

        func holdsTrack(_ id: String, _ index: Int) -> Bool {
            FileManager.default.fileExists(
                atPath: folder.file("Downloads/\(DownloadManager.folderName(of: id))/\(index).mp3").path)
        }
    }

    /// A source with one book; the account may change when it is asked for
    /// the details, for the address of a track or for the covers.
    private final class Source: AudioProvider {
        var details: () throws -> LibraryItemDetail = { throw ItemNotHere.fileGone }
        var asked = 0
        var onAddress: () -> Void = {}
        var onCover: () -> Void = {}
        var providerId: String { "download-account" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [.downloadable] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [Maer.LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            asked += 1
            return try details()
        }
        func coverURL(forItemId itemId: String) -> URL? {
            onCover()
            return nil
        }
        func streamURL(forContentPath contentPath: String) -> URL? {
            onAddress()
            return URL(string: contentPath)
        }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// Who is signed in when the download goes on.
    enum Change: CaseIterable, Sendable {
        case anotherUser, anotherServer, noServer, anotherMusicServer

        var itemId: String { (self == .anotherMusicServer ? "sub:album:" : "li_") + "account-1" }

        @MainActor func before() {
            if self == .anotherMusicServer {
                AppStorageKeys.set("https://music-a.example", for: AppStorageKeys.subsonicServerURL)
                AppStorageKeys.set("anna", for: AppStorageKeys.subsonicUsername)
            } else {
                DownloadAccountTests.signIn("anna")
            }
        }

        @MainActor func happens() {
            switch self {
            case .anotherUser: DownloadAccountTests.signIn("ben")
            case .anotherServer: DownloadAccountTests.signIn("anna", at: "https://books-b.example")
            case .noServer: AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInServer)
            case .anotherMusicServer: AppStorageKeys.set("https://music-b.example", for: AppStorageKeys.subsonicServerURL)
            }
        }
    }

    private static func signIn(_ user: String?, at server: String = "https://books-a.example") {
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(user, for: AppStorageKeys.absSignedInUser)
    }

    @Test("an account left while the covers are stored takes its download along: no mark, the tracks stay, under the stamp of their own server",
          arguments: Change.allCases)
    func theLastWaitsAskTheAccount(change: Change) async throws {
        let home = try await Home()
        defer { home.end() }
        change.before()
        let id = change.itemId, source = Source()
        source.onCover = { change.happens() }
        await home.manager.download(item: home.book(id), provider: source, kind: .audiobooks)
        #expect(home.manager.phase[id] == nil)
        #expect(!home.manager.downloadedItemIds.contains(id), "the title counts as loaded under the next account")
        #expect(home.manager.loadCachedDetail(forItemId: id) == nil, "its mark stands")
        #expect(home.holdsTrack(id, 0), "a loaded track is the device's")
        let stamps = AppStorageKeys.dictionary(AppStorageKeys.musicServerStamps) as? [String: [String: String]]
        let own = change == .anotherMusicServer ? MusicServerStamps.key(of: "https://music-a.example") : nil
        #expect(stamps?[MusicRowKind.download.rawValue]?[id] == own, "the tracks do not say which server they came from")
    }

    @Test("an account left between two tracks: the next account's server is not asked for the second one", arguments: Change.allCases)
    func eachTrackAsksTheAccount(change: Change) async throws {
        let home = try await Home()
        defer { home.end() }
        change.before()
        let id = change.itemId, source = Source()
        source.onAddress = { change.happens() }
        await home.manager.download(item: home.book(id, tracks: 2), provider: source, kind: .audiobooks)
        #expect(home.manager.phase[id] == nil)
        #expect(home.holdsTrack(id, 0))
        #expect(!home.server.requests.contains { $0.path == "/1.mp3" }, "the second track was asked with another account signed in")
    }

    @Test("an account that only got its name goes on, and so does a title of no server")
    func theSameAccountGoesOn() async throws {
        let home = try await Home()
        defer { home.end() }
        Self.signIn(nil)
        let source = Source()
        source.onAddress = { Self.signIn("anna") }
        await home.manager.download(item: home.book("li_account-2", tracks: 2), provider: source, kind: .audiobooks)
        #expect(home.manager.downloadedItemIds.contains("li_account-2"))
        source.onAddress = { Self.signIn("ben") }
        await home.manager.download(item: home.book("rss:feed:account-3", tracks: 2), provider: source, kind: .podcasts)
        #expect(home.manager.downloadedItemIds.contains("rss:feed:account-3"), "a file of a feed ended with a server's account")
    }

    @Test("a tap whose details arrive under the next account begins nothing and says no failure", arguments: Change.allCases, [true, false])
    func theDetailsAskTheAccount(change: Change, arrive: Bool) async throws {
        let home = try await Home()
        defer { home.end() }
        change.before()
        let id = change.itemId, source = Source(), book = home.book(id)
        source.details = {
            change.happens()
            if arrive { return book }
            throw ItemNotHere.fileGone
        }
        await home.manager.startDownload(itemId: id, kind: .audiobooks, provider: source)
        #expect(home.manager.phase[id] == nil && home.server.requests.isEmpty, "the tap of one account loads for the next")
        #expect(!DownloadManager.failedByHand.contains(id))
    }

    @Test("a paused download is not resumed under the next account, and a new tap there loads anew")
    func aPauseAsksTheAccount() async throws {
        let home = try await Home()
        defer { home.end() }
        Change.anotherUser.before()
        let id = Change.anotherUser.itemId, source = Source()
        home.manager._testHoldAsPaused(home.book(id), provider: source)
        Change.anotherUser.happens()
        let resumed = try #require(home.manager.resumeDownload(itemId: id))
        await resumed.value
        #expect(home.manager.phase[id] == nil && home.server.requests.isEmpty)
        await home.manager.download(item: home.book(id), provider: source, kind: .audiobooks)
        #expect(home.manager.downloadedItemIds.contains(id))
    }

    @Test("a tap whose details arrive after a sign out begins nothing and says no failure; one for a title of another server goes on",
          arguments: [true, false])
    func aSignOutEndsATapOnItsWay(arrive: Bool) async throws {
        let home = try await Home()
        defer { home.end() }
        Self.signIn("anna")
        let id = "li_signed-out", source = Source(), book = home.book(id)
        source.details = {
            home.manager.forgetHeld(ownedBy: ItemNamespace.isAudiobookshelf)
            if arrive { return book }
            throw ItemNotHere.fileGone
        }
        await home.manager.startDownload(itemId: id, kind: .audiobooks, provider: source)
        #expect(home.manager.phase[id] == nil && home.server.requests.isEmpty, "the tap loads after the sign out")
        #expect(!DownloadManager.failedByHand.contains(id))
        let song = "sub:album:signed-out", album = home.book(song)
        source.details = {
            home.manager.forgetHeld(ownedBy: ItemNamespace.isAudiobookshelf)
            return album
        }
        await home.manager.startDownload(itemId: song, kind: .music, provider: source)
        #expect(home.manager.downloadedItemIds.contains(song), "leaving one server ended the tap for another")
    }

    @Test("leaving a server takes the pauses and failures by hand of its titles, also without a download held, and no other's")
    func theRecordsByHandLeave() async throws {
        let home = try await Home()
        defer { home.end() }
        let ids: Set<String> = ["li_by-hand", "abspod:show:by-hand", "rss:feed:by-hand"]
        DownloadManager.pausedByHand = ids
        DownloadManager.failedByHand = ids
        home.manager.forgetHeld(ownedBy: ItemNamespace.isAudiobookshelf)
        #expect(DownloadManager.pausedByHand == ["rss:feed:by-hand"])
        #expect(DownloadManager.failedByHand == ["rss:feed:by-hand"])
    }

    @Test("a failure from before the leaving is gone after it, and the next tap loads")
    func aFailureLeavesToo() async throws {
        let home = try await Home()
        defer { home.end() }
        let id = "li_failed-before", source = Source()
        let audio = TrackSample.audioBytes(4_000)
        home.server.reply { _ in .answer(.status(404)) }
        await home.manager.download(item: home.book(id), provider: source, kind: .audiobooks)
        guard case .failed = home.manager.phase[id] else {
            Issue.record("the precondition: the download failed")
            return
        }
        home.manager.forgetHeld(ownedBy: ItemNamespace.isAudiobookshelf)
        #expect(home.manager.phase[id] == nil, "the next account sees the failure of the one before")
        home.server.reply { _ in .answer(.file(audio, type: "audio/mpeg")) }
        await home.manager.download(item: home.book(id), provider: source, kind: .audiobooks)
        #expect(home.manager.downloadedItemIds.contains(id), "the first tap of the next account loads nothing")
    }

    @Test("a transfer from before a restart ends when its server is left and lands no file; another title's goes on")
    func aTransferFromBeforeARestartEnds() async throws {
        let home = try await Home()
        defer { home.end() }
        home.server.reply { _ in .silence }
        func begin(_ id: String) async throws -> URLSessionDownloadTask {
            let dir = home.folder.file("Downloads/\(DownloadManager.folderName(of: id))")
            try #require(DownloadManager.settle(dir, for: id))
            let (tasks, began) = AsyncStream.makeStream(of: URLSessionDownloadTask.self)
            let request = URLRequest(url: home.server.url("/0.mp3"))
            let waiting = Task {
                try await home.downloader.download(request: request, to: dir.appendingPathComponent("0.mp3"),
                                                   onProgress: { _ in }, onTask: { began.yield($0) })
            }
            var arriving = tasks.makeAsyncIterator()
            let task = try #require(await arriving.next())
            await home.downloader.testLeaveUnheld(task.taskIdentifier)
            _ = await waiting.result
            return task
        }
        let theirs = try await begin("li_before-restart"), feeds = try await begin("rss:feed:before-restart")
        home.manager.forgetHeld(ownedBy: ItemNamespace.isAudiobookshelf)
        #expect(Set(home.downloader.unheldDestinations().keys) == [feeds.taskIdentifier], "the transfer still lands in the title's folder")
        #expect(home.downloader.endUnheld([theirs.taskIdentifier]) == nil, "it was ended once already")
        await home.downloader.endUnheld([feeds.taskIdentifier])?.value // may be nil: it is the one still written down
        #expect(home.downloader.unheldDestinations().isEmpty)
        #expect(feeds.state != .running, "the ended transfer runs on: \(feeds.state.rawValue)")
    }

    @Test("the download while listening loads no book of an account left while its details were read")
    func thePreloadAsksTheAccount() async throws {
        let home = try await Home()
        defer { home.end() }
        Change.anotherUser.before()
        let id = Change.anotherUser.itemId, source = Source()
        let sized = TrackSample.book(id, path: home.server.url("/0.mp3").absoluteString, size: 4_000)
        source.details = {
            Change.anotherUser.happens()
            return sized
        }
        var router = ItemRouter.empty
        router.provider = { _ in source }
        AppStorageKeys.set(true, for: AppStorageKeys.audiobookPreloadEnabled)
        await AudiobookPreloader.run(started: id, library: LibraryViewModel(provider: MockProvider(), database: home.folder.database()),
                                     router: router, downloads: home.manager, onWiFi: { true })
        #expect(home.server.requests.isEmpty && !home.manager.downloadedItemIds.contains(id))
        #expect(AudiobookPreloader.owned.isEmpty)
    }

    /// Where the account is left in a run of the automatic download.
    enum Moment: CaseIterable, Sendable { case detailsArrive, detailsFail, firstDownload }

    @Test("the automatic download asks and loads nothing more once the account of its shows was left, in this show and the next, and keeps the reason of before",
          arguments: Moment.allCases)
    func theAutomaticRunAsksTheAccount(moment: Moment) async throws {
        Change.anotherUser.before()
        let settings = OwnDefaults()
        defer { settings.remove() }
        let disk = AutoDownloadByHandTests.Disk(), source = Source()
        source.details = {
            if moment != .firstDownload { Change.anotherUser.happens() }
            if moment == .detailsFail { throw ItemNotHere.fileGone }
            return AutoDownloadByHandTests.detail("abspod:any", tracks: [])
        }
        disk.onAsk = { _ in Change.anotherUser.happens() }
        let shows = (0..<2).map { index in
            let show = "auto-account-\(index)-\(UUID().uuidString)"
            settings.defaults.set(true, forKey: PodcastAutoDownload.flagKey(show))
            settings.defaults.set(2, forKey: PodcastAutoDownload.keepKey(show))
            settings.defaults.set("before", forKey: PodcastAutoDownload.errorKey(show))
            return PodcastShow(id: show, title: "Show", author: nil, artworkURL: nil, description: nil,
                               feedURL: "https://feed.example/\(show).xml", episodes: (0..<2).map {
                PodcastEpisode(guid: "abspod:\(show):\($0)", title: "Episode", audioURL: "https://feed.example/\($0).mp3",
                               pubDate: Double(5_000_000 - $0 * 1_000), duration: 60)
            })
        }
        var router = ItemRouter.empty
        router.provider = { _ in source }
        await PodcastAutoDownload.run(shows: shows, router: router, disk: disk, wifi: { true },
                                      place: PodcastAutoDownload.Place(defaults: settings.defaults, note: { _ in }), playState: { _ in .unplayed })
        #expect(source.asked == 1, "the run asks the server of the next account for the episodes of the one before")
        #expect(disk.asked.count == (moment == .firstDownload ? 1 : 0), "the run loads an episode of one account for the next")
        #expect(shows.allSatisfy { settings.defaults.string(forKey: PodcastAutoDownload.errorKey($0.id)) == "before" })
    }

    @Test("the download while listening asks for no second book once the account was left at the first")
    func thePreloadAsksOnce() async throws {
        let home = try await Home()
        defer { home.end() }
        Change.anotherUser.before()
        let source = Source()
        source.details = {
            Change.anotherUser.happens()
            throw ItemNotHere.fileGone
        }
        var router = ItemRouter.empty
        router.provider = { _ in source }
        AppStorageKeys.set(true, for: AppStorageKeys.audiobookPreloadEnabled)
        let library = LibraryViewModel(provider: MockProvider(), database: home.folder.database())
        library.continueListening = [LibraryEntry(item: LibraryItem(id: "li_second", media: nil, addedAt: nil), progress: nil)]
        await AudiobookPreloader.run(started: "li_first", library: library, router: router, downloads: home.manager, onWiFi: { true })
        #expect(source.asked == 1, "the next account's server is asked for a book of the one before")
    }
}
#endif
