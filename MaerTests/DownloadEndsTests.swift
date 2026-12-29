// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Combine
import Testing
@testable import Maer

/// How a download ends: whole only with audio in every track, and a cancel,
/// a pause and a delete hold at every moment, also before the transfer
/// exists and after its last track.
@MainActor
@Suite(.ownStores)
struct DownloadEndsTests {
    /// A manager over a folder of its own, with a downloader of its own.
    @MainActor
    private struct Home {
        let folder: OwnFolder
        let downloader: FileDownloader
        let manager: DownloadManager

        init() async throws {
            let own = try #require(OwnStores.current)
            folder = try OwnFolder()
            downloader = FileDownloader(identifier: "own-\(UUID().uuidString)", defaults: own.defaults)
            manager = DownloadManager(documents: folder.url, database: folder.database(), downloader: downloader)
            await manager.ensureScanned()
        }

        func end() {
            downloader.testEndSession()
            folder.remove()
        }

        func trackFile(_ id: String, _ index: Int) -> URL {
            folder.file("Downloads/\(DownloadManager.folderName(of: id))/\(index).mp3")
        }
    }

    /// Books of tracks by address. `onAddress` runs when a download asks for
    /// the address of a track, `onCover` when it asks for the covers, after
    /// its last track.
    final class Source: AudioProvider {
        var onAddress: (() -> Void)?
        var onCover: (() -> Void)?
        var providerId: String { "download-ends" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [.downloadable] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [Maer.LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw ItemNotHere.fileGone }
        func coverURL(forItemId itemId: String) -> URL? {
            onCover?()
            return nil
        }
        func streamURL(forContentPath contentPath: String) -> URL? {
            onAddress?()
            return URL(string: contentPath)
        }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    private static func book(_ id: String, _ tracks: [URL]) -> LibraryItemDetail {
        LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(metadata: nil, duration: Double(tracks.count), chapters: nil,
                                    tracks: tracks.enumerated().map {
                ABSAudioTrack(index: $0.offset, startOffset: Double($0.offset), duration: 1,
                              contentUrl: $0.element.absoluteString, metadata: nil)
            }),
            userMediaProgress: nil)
    }

    private static let audio = LoopbackServer.Answer.file(TrackSample.audioBytes(4_000), type: "audio/mpeg")

    // MARK: Whole means audio

    @Test("a track that is a page of text fails the download; the title is not marked, and the next attempt loads that track again")
    func aPageOfTextIsNoTrack() async throws {
        let home = try await Home()
        defer { home.end() }
        let audio = Self.audio
        let server = try await LoopbackServer.start { request in
            request.path == "/1.mp3"
                ? .answer(.file(Data("<html><body>Please sign in</body></html>".utf8), type: "text/html"))
                : .answer(audio)
        }
        defer { server.stop() }
        let id = "li_page-\(UUID().uuidString)"
        let source = Source()
        let book = Self.book(id, [server.url("/0.mp3"), server.url("/1.mp3")])
        await home.manager.download(item: book, provider: source, kind: .audiobooks)
        guard case .failed = home.manager.phase[id] else {
            Issue.record("a page of text counts as a track: \(String(describing: home.manager.phase[id]))"); return
        }
        #expect(!home.manager.isDownloaded(itemId: id))
        #expect(home.manager.loadCachedDetail(forItemId: id) == nil, "the title is marked for offline")

        server.reply { _ in .answer(audio) }
        await home.manager.download(item: book, provider: source, kind: .audiobooks)
        #expect(home.manager.isDownloaded(itemId: id), "the next attempt did not heal it")
        #expect(server.requests.map(\.path) == ["/0.mp3", "/1.mp3", "/1.mp3"], "the good track was loaded again")
    }

    @Test("a file with two ID3 tags is audio of the kind behind them; tags with a page of text behind them are none")
    func severalTagsAreAudio() throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        /// A tag of `count` bytes behind its head of ten.
        func tag(_ count: UInt8) -> Data {
            Data([0x49, 0x44, 0x33, 4, 0, 0, 0, 0, 0, count]) + Data(repeating: 0, count: Int(count))
        }
        let frame = TrackSample.audioBytes(400)
        let two = try folder.write(tag(20) + tag(7) + frame, to: "two.mp3")
        #expect(DownloadManager.sniffAudio(two) == .audio("mp3"), "the second tag was read as a frame")
        let one = try folder.write(tag(20) + frame, to: "one.mp3")
        #expect(DownloadManager.sniffAudio(one) == .audio("mp3"))
        let page = try folder.write(tag(20) + tag(7) + Data("<html></html>".utf8), to: "page.mp3")
        #expect(DownloadManager.sniffAudio(page) == .notAudio)
    }

    // MARK: Cancel, pause and delete at every moment

    @Test("a cancel before the transfer exists ends it: the title is not loaded")
    func aCancelBeforeTheTransferHolds() async throws {
        let home = try await Home()
        defer { home.end() }
        let audio = Self.audio
        let server = try await LoopbackServer.start { _ in .answer(audio) }
        defer { server.stop() }
        let id = "li_early-cancel-\(UUID().uuidString)"
        let source = Source()
        source.onAddress = { home.manager.cancelDownload(itemId: id) }
        await home.manager.download(item: Self.book(id, [server.url("/0.mp3")]), provider: source, kind: .audiobooks)
        #expect(home.manager.phase[id] == nil, "it stands as \(String(describing: home.manager.phase[id]))")
        #expect(!home.manager.isDownloaded(itemId: id), "the cancelled download counts as loaded")
    }

    @Test("a pause before the transfer exists holds it")
    func aPauseBeforeTheTransferHolds() async throws {
        let home = try await Home()
        defer { home.end() }
        let audio = Self.audio
        var slow = audio
        slow.delay = .seconds(1)
        let server = try await LoopbackServer.start { [slow] _ in .answer(slow) }
        defer { server.stop() }
        let id = "li_early-pause-\(UUID().uuidString)"
        let source = Source()
        source.onAddress = { home.manager.pauseDownload(itemId: id) }
        await home.manager.download(item: Self.book(id, [server.url("/0.mp3")]), provider: source, kind: .audiobooks)
        #expect(home.manager.phase[id] == .paused(0), "it stands as \(String(describing: home.manager.phase[id]))")
        #expect(!home.manager.isDownloaded(itemId: id), "the paused download went on to its end")
    }

    @Test("a cancel or a delete after the last track, while the covers are stored, leaves no download",
          arguments: [true, false])
    func anEndAfterTheLastTrackHolds(deletes: Bool) async throws {
        let home = try await Home()
        defer { home.end() }
        let audio = Self.audio
        let server = try await LoopbackServer.start { _ in .answer(audio) }
        defer { server.stop() }
        let id = "li_late-\(UUID().uuidString)"
        let source = Source()
        source.onCover = {
            if deletes { home.manager.deleteDownload(itemId: id) } else { home.manager.cancelDownload(itemId: id) }
        }
        await home.manager.download(item: Self.book(id, [server.url("/0.mp3")]), provider: source, kind: .audiobooks)
        #expect(home.manager.phase[id] == nil)
        #expect(!home.manager.isDownloaded(itemId: id), "the title counts as loaded")
        #expect(home.manager.loadCachedDetail(forItemId: id) == nil, "its mark stands and the next start takes it for loaded")
        #expect(FileManager.default.fileExists(atPath: home.trackFile(id, 0).path) == !deletes,
                "a cancel keeps the finished tracks, a delete none")
    }

    @Test("a cancelled download that had failed loads at the next tap")
    func aCancelClearsAFailure() async throws {
        let home = try await Home()
        defer { home.end() }
        let audio = Self.audio
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        defer { server.stop() }
        let id = "li_failed-\(UUID().uuidString)"
        let source = Source()
        let book = Self.book(id, [server.url("/0.mp3")])
        await home.manager.download(item: book, provider: source, kind: .audiobooks)
        guard case .failed = home.manager.phase[id] else { Issue.record("the precondition: it failed"); return }
        home.manager.cancelDownload(itemId: id)
        #expect(home.manager.phase[id] == nil, "the failure stands after the cancel")
        server.reply { _ in .answer(audio) }
        #expect(await home.manager.download(item: book, provider: source, kind: .audiobooks), "the tap loaded nothing")
        #expect(home.manager.isDownloaded(itemId: id))
    }

    @Test("deleting every download ends the running, paused and failed ones too, with their records")
    func deletingAllReachesTheHeldOnes() async throws {
        let home = try await Home()
        defer { home.end() }
        let source = Source()
        let nowhere = URL(string: "http://127.0.0.1:9/0.mp3")!
        let paused = "li_paused", running = "li_running", failed = "li_failed", recorded = "li_recorded"
        home.manager._testHoldAsPaused(Self.book(paused, [nowhere]), provider: source)
        let task = URLSession.shared.downloadTask(with: nowhere)
        home.manager._testHoldAsDownloading(Self.book(running, [nowhere]), provider: source, task: task)
        // No track fails at once, without a transfer.
        await home.manager.download(item: Self.book(failed, []), provider: source, kind: .audiobooks)
        DownloadManager.failedByHand.insert(failed)
        // Paused in an earlier start: only its record and its parts are here.
        DownloadManager.pausedByHand.insert(recorded)
        try home.folder.write(TrackSample.audioBytes(400), to: "Downloads/\(recorded)/0.mp3")

        home.manager.deleteAllDownloads()
        #expect(home.manager.phase[paused] == nil, "the paused one stands")
        #expect(home.manager.phase[failed] == nil, "the failed one stands")
        #expect(task.state == .canceling || task.state == .completed, "the running one goes on: \(task.state.rawValue)")
        #expect(DownloadManager.failedByHand.isEmpty && DownloadManager.pausedByHand.isEmpty, "a record stands")
        #expect(!FileManager.default.fileExists(atPath: home.folder.file("Downloads/\(recorded)").path), "the parts of a paused one stay")
    }

    @Test("the row that deletes everything has something to delete while a download is only paused or running; the row of a kind has not")
    func theRowReachesTheHeldOnes() async throws {
        let home = try await Home()
        defer { home.end() }
        let nowhere = URL(string: "http://127.0.0.1:9/0.mp3")!
        var wakes = 0
        let watch = home.manager.progress.held.objectWillChange.sink { wakes += 1 }
        defer { watch.cancel() }
        #expect(StorageDeleteRow.ids(of: nil, in: home.manager).isEmpty, "there is nothing to delete")
        home.manager._testHoldAsPaused(Self.book("li_paused", [nowhere]), provider: Source())
        #expect(StorageDeleteRow.ids(of: nil, in: home.manager) == ["li_paused"], "the paused one cannot be deleted")
        #expect(StorageDeleteRow.ids(of: .audiobooks, in: home.manager).isEmpty, "the row of a kind deletes finished ones")
        #expect(wakes == 1, "the row does not hear that a download stands")
        home.manager._testHoldAsDownloading(Self.book("li_paused", [nowhere]), provider: Source())
        #expect(wakes == 1, "a step of the same download wakes the row")
        home.manager._testHoldAsPaused(Self.book("li_paused", [nowhere]), provider: Source())
        home.manager.deleteAllDownloads()
        #expect(StorageDeleteRow.ids(of: nil, in: home.manager).isEmpty)
        #expect(wakes == 2, "the row does not hear that none stands any more")
    }

    @Test("a cancel while a silent download asks for the Wi-Fi ends it")
    func aCancelWhileTheWifiIsAskedHolds() async throws {
        let home = try await Home()
        defer { home.end() }
        home.downloader.testSetSilence(limit: 0.3, tick: 0.1)
        let server = try await LoopbackServer.start { _ in .silence }
        defer { server.stop() }
        let id = "li_silent-cancel-\(UUID().uuidString)"
        let manager = home.manager
        manager.onWiFi = { manager.cancelDownload(itemId: id); return false }
        await manager.download(item: Self.book(id, [server.url("/0.mp3")]), provider: Source(), kind: .audiobooks, wifiOnly: true)
        #expect(manager.phase[id] == nil, "it stands as \(String(describing: manager.phase[id]))")
    }

    @Test("a download folder that cannot be listed holds no track and leaves a line")
    func anUnlistedFolderIsSaid() throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let track = try folder.write(TrackSample.audioBytes(400), to: "shut/0.mp3")
        let shut = track.deletingLastPathComponent()
        let since = Date()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: shut.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shut.path) }
        #expect(DownloadManager.folderFiles(shut).isEmpty)
        #expect(try !AppLogLines.library(since: since, prefix: "DOWNLOADS folder not listed: ").isEmpty, "an offline book streams, and no line says why")
    }

    // MARK: Marks read late

    @Test("a walk that began before the marks were read clears no folder; one that began with them clears the old ones")
    func aWalkWithoutMarksClearsNothing() async throws {
        let home = try await Home()
        defer { home.end() }
        let old = Date().addingTimeInterval(-8 * 24 * 3600)
        let track = try home.folder.write(TrackSample.audioBytes(400), to: "Downloads/li_old/0.mp3")
        let dir = track.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: dir)
        home.manager._testClearRemnants(["li_old": old], marksRead: false, now: Date())
        #expect(FileManager.default.fileExists(atPath: dir), "a whole download went as a remnant")
        home.manager._testClearRemnants(["li_old": old], marksRead: true, now: Date())
        #expect(!FileManager.default.fileExists(atPath: dir), "the counterpart: nothing is cleared at all")
    }

    @Test("marks the start could not read count once they are read: the title is downloaded without another start")
    func marksReadLateCount() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let database = try await PlantedStores.unreadableDatabase(["download_meta"], at: folder.file("maer.sqlite").path)
        let id = "li_late-mark"
        try folder.write(TrackSample.audioBytes(400), to: "Downloads/\(id)/0.mp3")
        let manager = DownloadManager(documents: folder.url, database: database)
        await manager.ensureScanned()
        try #require(manager.startIncomplete && manager.downloadedItemIds.isEmpty, "the precondition: no mark was read")

        let connection = try database.connection()
        try await connection.execute("DROP TABLE download_meta")
        let rows = try await KeyedRowStore<LibraryItemDetail>(connection: connection, table: .downloadMeta)
        _ = try await rows.apply(previous: [:], current: [id: Self.book(id, [URL(string: "http://127.0.0.1:9/0.mp3")!])])
        // Any write reads the marks first.
        manager.deleteDownload(itemId: "li_none")
        await manager.awaitPendingWrites()
        try #require(manager.loadCachedDetail(forItemId: id) != nil, "the precondition: the mark was read")
        await manager.ensureScanned()
        #expect(manager.isDownloaded(itemId: id), "the title stays unknown until the next start")
    }

    // MARK: Whose parts

    /// Only the ids of a Subsonic server collide between two servers.
    @Test("parts loaded from one music server are not completed from another; on the same server they are")
    func partsStayWithTheirServer() async throws {
        let home = try await Home()
        defer { home.end() }
        let audio = Self.audio
        let server = try await LoopbackServer.start { request in
            request.path.hasSuffix("/1.mp3") ? .answer(.status(404)) : .answer(audio)
        }
        defer { server.stop() }
        let id = "sub:album:7"
        let source = Source()
        func load(_ name: String) async {
            await home.manager.download(item: Self.book(id, [server.url("/\(name)/0.mp3"), server.url("/\(name)/1.mp3")]),
                                        provider: source, kind: .music)
        }
        AppStorageKeys.set("https://one.example", for: AppStorageKeys.subsonicServerURL)
        await load("one")
        await load("one")
        #expect(server.requests.map(\.path) == ["/one/0.mp3", "/one/1.mp3", "/one/1.mp3"], "the parts of the same server were loaded again")
        AppStorageKeys.set("https://two.example", for: AppStorageKeys.subsonicServerURL)
        server.reply { _ in .answer(audio) }
        await load("two")
        #expect(server.requests.map(\.path).suffix(2) == ["/two/0.mp3", "/two/1.mp3"],
                "the title mixes the files of two servers: \(server.requests.map(\.path))")
        #expect(home.manager.isDownloaded(itemId: id))
    }

    @Test("a download of one music server is no file and no detail of the same id on another, and is back with its server")
    func aDownloadAnswersItsServerAlone() async throws {
        let home = try await Home()
        defer { home.end() }
        let audio = Self.audio
        let server = try await LoopbackServer.start { _ in .answer(audio) }
        defer { server.stop() }
        let id = "sub:album:9"
        AppStorageKeys.set("https://one.example", for: AppStorageKeys.subsonicServerURL)
        await home.manager.download(item: Self.book(id, [server.url("/0.mp3")]), provider: Source(), kind: .music)
        try #require(home.manager.localTrackMap(forItemId: id).count == 1)
        AppStorageKeys.set("https://two.example", for: AppStorageKeys.subsonicServerURL)
        #expect(home.manager.localTrackMap(forItemId: id).isEmpty, "the other server's title plays these files")
        #expect(home.manager.loadCachedDetail(forItemId: id) == nil, "the other server's title shows these tracks")
        AppStorageKeys.set("https://one.example", for: AppStorageKeys.subsonicServerURL)
        #expect(home.manager.localTrackMap(forItemId: id).count == 1 && home.manager.loadCachedDetail(forItemId: id) != nil)
    }

    @Test("a tap loads the title of the server signed in now, although a finished download of another server lies under its id: every file is this server's")
    func aFinishedDownloadOfAnotherServerGivesWay() async throws {
        let home = try await Home()
        defer { home.end() }
        let audio = Self.audio
        let server = try await LoopbackServer.start { _ in .answer(audio) }
        defer { server.stop() }
        let id = "sub:album:11"
        AppStorageKeys.set("https://one.example", for: AppStorageKeys.subsonicServerURL)
        await home.manager.download(item: Self.book(id, [server.url("/one/0.mp3")]), provider: Source(), kind: .music)
        try #require(home.manager.isDownloaded(itemId: id))
        AppStorageKeys.set("https://two.example", for: AppStorageKeys.subsonicServerURL)
        await home.manager.download(item: Self.book(id, [server.url("/two/0.mp3"), server.url("/two/1.mp3")]), provider: Source(), kind: .music)
        #expect(server.requests.map(\.path) == ["/one/0.mp3", "/two/0.mp3", "/two/1.mp3"],
                "the title plays a file of the other server: \(server.requests.map(\.path))")
        #expect(home.manager.isDownloaded(itemId: id) && home.manager.localTrackMap(forItemId: id).count == 2)
        #expect(home.manager.loadCachedDetail(forItemId: id)?.media.tracks?.first?.contentUrl.contains("/two/") == true)
        await home.manager.awaitPendingWrites()
        AppStorageKeys.set("https://one.example", for: AppStorageKeys.subsonicServerURL)
        #expect(!home.manager.isDownloaded(itemId: id), "the files of the second server count at the first")
    }

    @Test("an album of the same length is loaded too, not taken for downloaded")
    func theSameLengthIsLoadedToo() async throws {
        let home = try await Home()
        defer { home.end() }
        let audio = Self.audio
        let server = try await LoopbackServer.start { _ in .answer(audio) }
        defer { server.stop() }
        let id = "sub:album:12"
        for name in ["one", "two"] {
            AppStorageKeys.set("https://\(name).example", for: AppStorageKeys.subsonicServerURL)
            await home.manager.download(item: Self.book(id, [server.url("/\(name)/0.mp3")]), provider: Source(), kind: .music)
            #expect(home.manager.isDownloaded(itemId: id), "\(name)")
        }
        #expect(server.requests.map(\.path) == ["/one/0.mp3", "/two/0.mp3"], "the tap did nothing")
    }

    @Test("what loads by itself leaves the finished download of another server where it is")
    func anAutomatismTakesNothingAway() async throws {
        let home = try await Home()
        defer { home.end() }
        home.manager.onWiFi = { true }
        let audio = Self.audio
        let server = try await LoopbackServer.start { _ in .answer(audio) }
        defer { server.stop() }
        let id = "sub:album:13"
        AppStorageKeys.set("https://one.example", for: AppStorageKeys.subsonicServerURL)
        await home.manager.download(item: Self.book(id, [server.url("/one/0.mp3")]), provider: Source(), kind: .music)
        AppStorageKeys.set("https://two.example", for: AppStorageKeys.subsonicServerURL)
        let other = Self.book(id, [server.url("/two/0.mp3"), server.url("/two/1.mp3")])
        #expect(!(await home.manager.download(item: other, provider: Source(), kind: .audiobooks, wifiOnly: true)))
        #expect(!(await home.manager.fetchMissing(item: other, provider: Source())))
        #expect(server.requests.map(\.path) == ["/one/0.mp3"])
        AppStorageKeys.set("https://one.example", for: AppStorageKeys.subsonicServerURL)
        #expect(home.manager.isDownloaded(itemId: id) && home.manager.localTrackMap(forItemId: id).count == 1)
    }

    /// Whether the finished download of one server gives way to a tap on
    /// another: `servers` are the address at the download and at the tap.
    private func isKept(_ id: String, at first: String?, then second: String, tracks: Int,
                        between: () -> Void = {}) async throws -> Bool {
        let home = try await Home()
        defer { home.end() }
        let audio = Self.audio
        let server = try await LoopbackServer.start { _ in .answer(audio) }
        defer { server.stop() }
        if let first { AppStorageKeys.set(first, for: AppStorageKeys.subsonicServerURL) }
        await home.manager.download(item: Self.book(id, [server.url("/one/0.mp3")]), provider: Source(), kind: .music)
        try #require(home.manager.isDownloaded(itemId: id))
        between()
        AppStorageKeys.set(second, for: AppStorageKeys.subsonicServerURL)
        await home.manager.download(item: Self.book(id, (0..<tracks).map { server.url("/two/\($0).mp3") }), provider: Source(), kind: .music)
        return server.requests.map(\.path) == ["/one/0.mp3"] && FileManager.default.fileExists(atPath: home.trackFile(id, 0).path)
    }

    @Test("a finished download stays while the other server has given no track of the title")
    func nothingGoesBeforeTheDetail() async throws {
        #expect(try await isKept("sub:album:14", at: "https://one.example", then: "https://two.example", tracks: 0))
    }

    @Test("a server that moved is no other server: a tap loads nothing again and nothing goes")
    func aMovedServerKeepsItsDownload() async throws {
        #expect(try await isKept("sub:album:15", at: "https://one.example", then: "https://new.example", tracks: 1) {
            MusicServerStampBook.move(from: "https://one.example", to: "https://new.example")
        })
    }

    @Test("a finished download whose server nobody noted is not taken for another server's")
    func anUnknownServerIsNoOther() async throws {
        #expect(try await isKept("sub:album:16", at: nil, then: "https://two.example", tracks: 1))
    }

    // MARK: The mirror and the Wi-Fi

    @Test("a pause and a cancel of a Gutenberg file do not ask for the mirror; a failure does")
    func aPauseIsNoFailureOfWww() {
        #expect(!FileDownloader.asksMirror(after: DownloadCancelledError(resumeData: nil)), "a pause goes on from the mirror")
        #expect(!FileDownloader.asksMirror(after: CancellationError()))
        #expect(FileDownloader.asksMirror(after: DownloadStatusError(status: 503)))
        #expect(FileDownloader.asksMirror(after: URLError(.timedOut)))
    }

    @Test("a download over Wi-Fi only never asks over cellular or the hotspot of a phone; one by hand may", arguments: [true, false])
    func wifiOnlyStaysOffCellular(wifiOnly: Bool) async throws {
        let home = try await Home()
        defer { home.end() }
        let server = try await LoopbackServer.start { _ in .silence }
        defer { server.stop() }
        let id = "li_wifi-\(UUID().uuidString)"
        let source = Source()
        let run = Task {
            await home.manager.download(item: Self.book(id, [server.url("/0.mp3")]), provider: source,
                                        kind: .audiobooks, wifiOnly: wifiOnly)
        }
        await eventually("the transfer runs") { home.manager._testAllowsCellular(id) != nil }
        #expect(home.manager._testAllowsCellular(id) == !wifiOnly)
        #expect(home.manager._testAllowsHotspot(id) == !wifiOnly, "the load ahead goes on over a phone's hotspot")
        home.manager.cancelDownload(itemId: id)
        _ = await run.value
    }

    @Test("the missing tracks of a download load by themselves only where that may be, and over Wi-Fi only", arguments: [true, false])
    func missingTracksWaitForWiFi(may: Bool) async throws {
        let home = try await Home()
        defer { home.end() }
        home.manager.onWiFi = { may }
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        defer { server.stop() }
        let id = "li_missing-\(UUID().uuidString)"
        let source = Source()
        var overCellular: Bool?
        source.onAddress = { overCellular = home.manager._testMayUseCellular(id) }
        let began = await home.manager.fetchMissing(item: Self.book(id, [server.url("/0.mp3")]), provider: source)
        #expect(began == may, "missing tracks load where nothing may load by itself")
        #expect(overCellular == (may ? false : nil), "the missing tracks may go over cellular")
    }

    @Test("no byte on a download over Wi-Fi only holds it for the next run while the Wi-Fi is gone; with Wi-Fi, and on one by hand, it is a failure",
          arguments: [(true, false), (true, true), (false, false)])
    func aSilenceOverWifiOnlyHolds(wifiOnly: Bool, onWiFi: Bool) async throws {
        let home = try await Home()
        defer { home.end() }
        home.manager.onWiFi = { onWiFi }
        home.downloader.testSetSilence(limit: 0.3, tick: 0.1)
        let server = try await LoopbackServer.start { _ in .silence }
        defer { server.stop() }
        let id = "li_silent-\(UUID().uuidString)"
        let source = Source()
        await home.manager.download(item: Self.book(id, [server.url("/0.mp3")]), provider: source,
                                    kind: .audiobooks, wifiOnly: wifiOnly)
        if wifiOnly, !onWiFi {
            #expect(home.manager.phase[id] == .paused(0), "it stands as \(String(describing: home.manager.phase[id]))")
            #expect(!DownloadManager.pausedByHand.contains(id), "the next run would leave it")
        } else {
            guard case .failed = home.manager.phase[id] else {
                Issue.record("a silent server is no failure: \(String(describing: home.manager.phase[id]))"); return
            }
        }
    }

    /// A server with headers is asked for the end of its redirects first,
    /// and without a way out that question fails at once instead of waiting.
    @Test("a server with headers that cannot be asked holds a download over Wi-Fi only for the next run while the Wi-Fi is gone; else it is a failure",
          arguments: [(true, false), (true, true), (false, false)])
    func aServerWithHeadersOutOfReachHolds(wifiOnly: Bool, onWiFi: Bool) async throws {
        let home = try await Home()
        defer { home.end() }
        home.manager.onWiFi = { onWiFi }
        home.manager.pausesBeforeAsking = {}
        let server = try await LoopbackServer.start { _ in .hangUp }
        defer { server.stop() }
        let id = "li_headers-\(UUID().uuidString)"
        await ServerHeaders.$witness.withValue(GateHeader.headers(port: Int(server.port)).keys()) {
            await home.manager.download(item: Self.book(id, [server.url("/0.mp3")]), provider: Source(),
                                        kind: .audiobooks, wifiOnly: wifiOnly)
        }
        #expect(server.requests.contains { $0.header(GateHeader.name) == GateHeader.value },
                "the precondition: the question for the end carried the headers")
        if wifiOnly, !onWiFi {
            #expect(home.manager.phase[id] == .paused(0), "it stands as \(String(describing: home.manager.phase[id]))")
            #expect(!DownloadManager.pausedByHand.contains(id), "the next run would leave it")
        } else {
            guard case .failed = home.manager.phase[id] else {
                Issue.record("a server out of reach is no failure: \(String(describing: home.manager.phase[id]))"); return
            }
        }
    }

    // MARK: A gap in the network between two tracks

    private nonisolated final class Line: Sendable {
        private let state = Mutex(false)
        var isUp: Bool {
            get { state.withLock { $0 } }
            set { state.withLock { $0 = newValue } }
        }
    }

    /// A server that takes its sign-in in the address and hangs up on the
    /// second song until `isBack`.
    private static func gap() async throws -> (server: LoopbackServer, songs: [URL], isBack: Line) {
        let audio = Self.audio, isBack = Line()
        let server = try await LoopbackServer.start { request in
            request.query("id") == "1" || isBack.isUp ? .answer(audio) : .hangUp
        }
        let songs = ["1", "2"].map { server.url("/rest/stream.view?id=\($0)&u=anna&t=0a1b&s=salt&v=1.16.1&c=Maer&f=json") }
        return (server, songs, isBack)
    }

    @Test("a gap in the network between two songs is waited out: the download goes on where it stood", arguments: [true, false])
    func aGapIsWaitedOut(isConnected: Bool) async throws {
        let home = try await Home()
        defer { home.end() }
        let (server, songs, isBack) = try await Self.gap()
        defer { server.stop() }
        try #require(songs.allSatisfy(SignInReach.rides), "the precondition: the address carries the sign-in")
        let id = "li_gap-\(UUID().uuidString)"
        var pauses = 0
        home.manager.isConnected = { isConnected || isBack.isUp }
        home.manager.pausesBeforeAsking = {
            pauses += 1
            if case .downloading = home.manager.phase[id] {} else { Issue.record("it stands as \(String(describing: home.manager.phase[id]))") }
            // Without a network it waits as long as that takes.
            if pauses == (isConnected ? 1 : 20) { isBack.isUp = true }
        }
        await home.manager.download(item: Self.book(id, songs), provider: Source(), kind: .music)
        #expect(home.manager.isDownloaded(itemId: id), "it ended as \(String(describing: home.manager.phase[id]))")
        #expect(server.requests.count { $0.query("id") == "1" } == 2, "the first song was loaded again")
    }

    @Test("a server that stays away while there is a network is a failure, after a few questions")
    func aServerThatStaysAwayFails() async throws {
        let home = try await Home()
        defer { home.end() }
        let (server, songs, _) = try await Self.gap()
        defer { server.stop() }
        let id = "li_away-\(UUID().uuidString)"
        home.manager.isConnected = { true }
        home.manager.pausesBeforeAsking = {}
        await home.manager.download(item: Self.book(id, songs), provider: Source(), kind: .music)
        guard case .failed = home.manager.phase[id] else {
            Issue.record("it stands as \(String(describing: home.manager.phase[id]))"); return
        }
        #expect(DownloadRetry.asksAgain(isConnected: true, asked: DownloadRetry.asks - 1), "a server is asked only once")
        #expect(!DownloadRetry.asksAgain(isConnected: true, asked: DownloadRetry.asks))
        #expect(DownloadRetry.asksAgain(isConnected: false, asked: 1000), "without a network it gives up")
    }

    @Test("pause and cancel hold while a download waits for the network", arguments: [true, false])
    func aWaitingDownloadIsStopped(pauses: Bool) async throws {
        let home = try await Home()
        defer { home.end() }
        let (server, songs, _) = try await Self.gap()
        defer { server.stop() }
        let id = "li_stopped-\(UUID().uuidString)"
        var waits = 0
        home.manager.isConnected = { false }
        home.manager.pausesBeforeAsking = {
            waits += 1
            if waits == 1 { if pauses { home.manager.pauseDownload(itemId: id) } else { home.manager.cancelDownload(itemId: id) } }
        }
        await home.manager.download(item: Self.book(id, songs), provider: Source(), kind: .music)
        #expect(waits == 1, "it waited on after the tap: \(waits)")
        if pauses {
            guard case .paused = home.manager.phase[id] else {
                Issue.record("it stands as \(String(describing: home.manager.phase[id]))"); return
            }
        } else {
            #expect(home.manager.phase[id] == nil, "it stands as \(String(describing: home.manager.phase[id]))")
        }
    }
}
#endif
