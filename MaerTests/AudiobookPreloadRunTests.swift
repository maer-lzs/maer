// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What a run of the download while listening does with books that are here:
/// which ones it counts as its own, which ones go and which ones stay.
@MainActor
@Suite(.serialized, .ownStores)
struct AudiobookPreloadRunTests {
    /// Books of one small track each, at a loopback server.
    private final class Shelf: AudioProvider {
        let track: URL
        /// Runs when the details of a book were asked for.
        var onDetail: ((String) async -> Void)?
        init(track: URL) { self.track = track }
        var providerId: String { "preload-run" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [.downloadable] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [Maer.LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            await onDetail?(itemId)
            return TrackSample.book(itemId, path: track.absoluteString, size: 4_000, seconds: 3_600)
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { URL(string: contentPath) }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    @MainActor
    private struct Home {
        let folder: OwnFolder
        let server: LoopbackServer
        let shelf: Shelf
        let manager: DownloadManager
        let library: LibraryViewModel
        let router: ItemRouter

        init() async throws {
            let bytes = TrackSample.audioBytes(4_000)
            folder = try OwnFolder()
            server = try await LoopbackServer.start { _ in .answer(.file(bytes, type: "audio/mpeg")) }
            let shelf = Shelf(track: server.url("/0.mp3"))
            self.shelf = shelf
            manager = DownloadManager(documents: folder.url, database: folder.database())
            library = LibraryViewModel(provider: MockProvider(), database: folder.database("library.sqlite"))
            var router = ItemRouter.empty
            router.provider = { _ in shelf }
            self.router = router
            await manager.ensureScanned()
        }

        func end() {
            server.stop()
            folder.remove()
        }

        /// A book that is here; the automatism's own when `own` says so.
        func load(_ id: String, own: Bool) async throws {
            await manager.download(item: try await shelf.fetchItemDetail(itemId: id), provider: shelf, kind: .audiobooks)
            try #require(manager.isDownloaded(itemId: id), "the precondition: \(id) is here")
            if own { AudiobookPreloader.owned.insert(id) }
        }

        func run(started: String? = nil, onWiFi: @escaping () async -> Bool = { true }) async {
            await AudiobookPreloader.run(started: started, library: library, router: router, downloads: manager, onWiFi: onWiFi)
        }
    }

    private static let day: Double = 86_400_000
    private static var now: Double { Date().timeIntervalSince1970 * 1000 }

    // MARK: Finished books

    /// After a sync the device keeps no backup, only what it sent.
    @Test("a finished automatic book whose stand was sent goes a day later; one finished just now and one still being heard stay")
    func aSentEndCounts() async throws {
        let home = try await Home()
        defer { home.end() }
        for id in ["li_done", "li_fresh", "li_open"] { try await home.load(id, own: true) }
        ListeningStore.noteFlushed("li_done", position: 3_600, atMs: Self.now - 2 * Self.day, epoch: nil)
        ListeningStore.noteFlushed("li_fresh", position: 3_600, atMs: Self.now - 1_000, epoch: nil)
        ListeningStore.noteFlushed("li_open", position: 100, atMs: Self.now - 2 * Self.day, epoch: nil)
        await home.run(onWiFi: { false })
        #expect(home.manager.downloadedItemIds == ["li_fresh", "li_open"], "here: \(home.manager.downloadedItemIds.sorted())")
        #expect(AudiobookPreloader.owned == ["li_fresh", "li_open"])
    }

    @Test("the library's newer answer decides: finished on another device goes, begun again there stays")
    func theLibrarysAnswerCounts() async throws {
        let home = try await Home()
        defer { home.end() }
        for id in ["li_there", "li_again"] { try await home.load(id, own: true) }
        ListeningStore.noteFlushed("li_there", position: 100, atMs: Self.now - 5 * Self.day, epoch: nil)
        ListeningStore.noteFlushed("li_again", position: 3_600, atMs: Self.now - 5 * Self.day, epoch: nil)
        func entry(_ id: String, _ progress: BookProgress) -> LibraryEntry {
            LibraryEntry(item: Maer.LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 3_600, chapters: nil, tracks: nil),
                                                addedAt: nil), progress: progress)
        }
        home.library._seedForUITest([
            entry("li_there", BookProgress(fraction: 1, isFinished: true, lastUpdate: Self.now - 2 * Self.day)),
            entry("li_again", BookProgress(fraction: 0.1, isFinished: false, lastUpdate: Self.now - 2 * Self.day, currentTime: 360)),
        ])
        await home.run(onWiFi: { false })
        #expect(home.manager.downloadedItemIds == ["li_again"], "here: \(home.manager.downloadedItemIds.sorted())")
    }

    // MARK: Whose book

    @Test("a book the person loads while a run asks for it, one they load again after a delete and the rest of one they began stay theirs")
    func whatThePersonLoadedStaysTheirs() async throws {
        let home = try await Home()
        defer { home.end() }
        AppStorageKeys.set(true, for: AppStorageKeys.audiobookPreloadEnabled)
        // Loaded by hand between the run's question for it and its download.
        var byHand: Task<Void, Never>?
        home.shelf.onDetail = { id in
            if byHand == nil, id == "li_meanwhile" {
                let started = Task {
                    _ = await home.manager.downloadByHand(item: TrackSample.book(id, path: home.shelf.track.absoluteString, size: 4_000),
                                                          provider: home.shelf, kind: .audiobooks)
                }
                byHand = started
                await started.value
            }
        }
        await home.run(started: "li_meanwhile")
        try #require(home.manager.isDownloaded(itemId: "li_meanwhile"))
        #expect(!AudiobookPreloader.owned.contains("li_meanwhile"), "the person's book counts as automatic")

        try await home.load("li_twice", own: true)
        home.manager.deleteDownload(itemId: "li_twice")
        try await home.load("li_twice", own: false)
        await home.run()
        #expect(!AudiobookPreloader.owned.contains("li_twice"), "loaded again by hand it still counts as automatic")

        DownloadManager.failedByHand.insert("li_begun")
        await home.run(started: "li_begun")
        try #require(home.manager.isDownloaded(itemId: "li_begun"), "the run may finish it")
        #expect(!AudiobookPreloader.owned.contains("li_begun"), "the person began it")
    }

    @Test("a book paused by hand is not loaded on by a run")
    func aPausedBookStaysPaused() async throws {
        let home = try await Home()
        defer { home.end() }
        AppStorageKeys.set(true, for: AppStorageKeys.audiobookPreloadEnabled)
        DownloadManager.pausedByHand.insert("li_paused")
        await home.run(started: "li_paused")
        #expect(!home.manager.isDownloaded(itemId: "li_paused"), "the run went over the pause")
        #expect(home.server.requests.isEmpty)
        #expect(DownloadManager.pausedByHand.contains("li_paused"))
    }

    @Test("a book the person began stays theirs when the first run fails and the second one finishes it")
    func aBegunBookStaysTheirsOverTwoRuns() async throws {
        let home = try await Home()
        defer { home.end() }
        AppStorageKeys.set(true, for: AppStorageKeys.audiobookPreloadEnabled)
        DownloadManager.failedByHand.insert("li_begun")
        home.server.reply { _ in .answer(.status(404)) }
        await home.run(started: "li_begun")
        try #require(!home.manager.isDownloaded(itemId: "li_begun"), "the precondition: the first run failed")
        let bytes = TrackSample.audioBytes(4_000)
        home.server.reply { _ in .answer(.file(bytes, type: "audio/mpeg")) }
        await home.run(started: "li_begun")
        try #require(home.manager.isDownloaded(itemId: "li_begun"), "the precondition: the second run finished it")
        #expect(!AudiobookPreloader.owned.contains("li_begun"), "the second attempt made it the automatism's")
    }

    @Test("parts no run began are the person's, also without a record; parts of a run stay its own until the person loads them")
    func partsBelongToWhoBeganThem() async throws {
        let home = try await Home()
        defer { home.end() }
        AppStorageKeys.set(true, for: AppStorageKeys.audiobookPreloadEnabled)
        for id in ["li_cut", "li_half", "li_taken"] { try home.folder.write(TrackSample.audioBytes(4_000), to: "Downloads/\(id)/0.mp3") }
        AudiobookPreloader.owned = ["li_half", "li_taken"]
        for id in ["li_cut", "li_half"] {
            await home.run(started: id)
            try #require(home.manager.isDownloaded(itemId: id), "the precondition: the run finished \(id)")
        }
        #expect(AudiobookPreloader.owned == ["li_half", "li_taken"], "own: \(AudiobookPreloader.owned.sorted())")
        await home.manager.downloadByHand(item: try await home.shelf.fetchItemDetail(itemId: "li_taken"), provider: home.shelf, kind: .audiobooks)
        #expect(AudiobookPreloader.owned == ["li_half"], "a book the person loaded counts as automatic")
    }

    // MARK: When it may run

    @Test("one mark that does not decode stops no run: other books load, the unread one is left alone, the own list stays")
    func anUnreadMarkStopsNoRun() async throws {
        let home = try await Home()
        defer { home.end() }
        AppStorageKeys.set(true, for: AppStorageKeys.audiobookPreloadEnabled)
        try await home.load("li_odd", own: false)
        await home.manager.awaitPendingWrites()
        let connection = try home.folder.database().connection()
        try await connection.execute("UPDATE download_meta SET payload = x'7b7d' WHERE key = 'li_odd'")
        let again = DownloadManager(documents: home.folder.url, database: home.folder.database())
        await again.ensureScanned()
        try #require(again.startIncomplete && !again.isDownloaded(itemId: "li_odd"), "the precondition: its mark did not decode")
        AudiobookPreloader.owned = ["li_mine"]
        let before = home.server.requests.count
        for id in ["li_odd", "li_new"] {
            await AudiobookPreloader.run(started: id, library: home.library, router: home.router, downloads: again, onWiFi: { true })
        }
        #expect(again.isDownloaded(itemId: "li_new"), "one unread mark switched the automatism off")
        #expect(home.server.requests.count == before + 1, "the book with the unread mark was taken")
        #expect(AudiobookPreloader.owned == ["li_mine", "li_new"])
    }

    @Test("a run at the start waits for the downloads to be read: its own books stay its own")
    func aRunWaitsForTheScan() async throws {
        let home = try await Home()
        defer { home.end() }
        try await home.load("li_own", own: true)
        await home.manager.awaitPendingWrites()
        let again = DownloadManager(documents: home.folder.url, database: home.folder.database())
        #expect(!again.hasScanned, "the precondition: the walk has not ended")
        await AudiobookPreloader.run(library: home.library, router: home.router, downloads: again, onWiFi: { false })
        #expect(AudiobookPreloader.owned == ["li_own"], "the run forgot what is its own")
    }

    @Test("with downloads that did not read a run decides nothing")
    func aRunOverUnreadDownloadsDecidesNothing() async throws {
        let home = try await Home()
        defer { home.end() }
        AppStorageKeys.set(true, for: AppStorageKeys.audiobookPreloadEnabled)
        let other = try OwnFolder()
        defer { other.remove() }
        let database = try await PlantedStores.unreadableDatabase(["download_meta"], at: other.file("maer.sqlite").path)
        let blind = DownloadManager(documents: other.url, database: database)
        AudiobookPreloader.owned = ["li_own"]
        await AudiobookPreloader.run(started: "li_new", library: home.library, router: home.router, downloads: blind, onWiFi: { true })
        #expect(AudiobookPreloader.owned == ["li_own"], "the run forgot what is its own")
        #expect(home.server.requests.isEmpty, "it loads without knowing what is here")
    }

    @Test("a Wi-Fi that is gone after the first book ends the run before the second")
    func aGoneWifiEndsTheRun() async throws {
        let home = try await Home()
        defer { home.end() }
        AppStorageKeys.set(true, for: AppStorageKeys.audiobookPreloadEnabled)
        home.library._seedForUITest(["li_second", "li_third"].map { id in
            LibraryEntry(item: Maer.LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 3_600, chapters: nil, tracks: nil),
                                                addedAt: nil),
                         progress: BookProgress(fraction: 0.5, isFinished: false, lastUpdate: Self.now, currentTime: 1_800))
        })
        try #require(Set(home.library.continueListening.map(\.id)) == ["li_second", "li_third"], "the precondition: more books are wanted")
        let server = home.server
        await home.run(started: "li_first", onWiFi: { server.requests.isEmpty })
        #expect(home.manager.downloadedItemIds == ["li_first"], "loaded without Wi-Fi: \(home.manager.downloadedItemIds.sorted())")
    }

    // MARK: The space

    @Test("a space made smaller than the books here removes one; the started one stays, and with the switch off all stay",
          arguments: [(true, ["li_started"]), (false, ["li_old", "li_started"])] as [(Bool, [String])])
    func aSmallerSpaceRemoves(on: Bool, stays: [String]) async throws {
        let home = try await Home()
        defer { home.end() }
        AppStorageKeys.set(on, for: AppStorageKeys.audiobookPreloadEnabled)
        // Smaller than any book: every one beyond the wanted ones is too much.
        AppStorageKeys.set(0, for: AppStorageKeys.audiobookPreloadBudgetGB)
        for id in ["li_old", "li_started"] { try await home.load(id, own: true) }
        await home.run(started: "li_started", onWiFi: { false })
        #expect(home.manager.downloadedItemIds == Set(stays), "here: \(home.manager.downloadedItemIds.sorted())")
    }
}
#endif
