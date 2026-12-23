// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Another person signs in during one of the short waits of the player: a
/// write to the disk after an answer, the write of a finished mark. What lies
/// under the title is theirs from then on.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(3)))
struct AnswerAcrossSignInTests {
    /// A source that keeps its marks on the device; its next write can be held.
    private final class Marked: AudioProvider {
        let file: String
        var holdsNextWrite = false
        private(set) var isHeld = false
        private var waiting: CheckedContinuation<Void, Never>?
        init(file: String) { self.file = file }
        var providerId: String { "marked" }
        var keepsMarksOnDevice: Bool { true }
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
                userMediaProgress: nil)
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { URL(fileURLWithPath: contentPath) }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            if holdsNextWrite {
                holdsNextWrite = false
                await withCheckedContinuation { waiting = $0; isHeld = true }
            }
        }
        func release() {
            isHeld = false
            waiting?.resume()
            waiting = nil
        }
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// A queue in memory that says when a removal goes to the disk.
    private final class Told: SyncQueueStorage {
        var held: [String: SyncQueue.PendingUpdate] = [:]
        var onWrite: (() -> Void)?
        func load() -> [String: SyncQueue.PendingUpdate] { held }
        func save(_ pending: [String: SyncQueue.PendingUpdate]) { held = pending }
        func awaitPendingWrites() async { onWrite?() }
        let startReadFailed = false
    }

    /// A folder with a silent minute, gone after the case.
    private static func withFolder(_ body: (_ folder: URL, _ file: URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("answer-sign-in-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) } // bearable, because the system clears its temporary folder
        let file = folder.appendingPathComponent("minute.wav")
        try SilentAudio.wav(seconds: 60).write(to: file)
        try await body(folder, file)
    }

    private static func waiting(at position: Double, minutesAgo: Double) -> SyncQueue.PendingUpdate {
        SyncQueue.PendingUpdate(currentTime: position, duration: 60, isFinished: false, queuedAt: RestoreAsksFirstTests.ago(minutesAgo))
    }

    /// The register of the downloads takes the server's place first, and
    /// that is a write to the disk. The server is at 45, this device began at
    /// 31 and an older stand waits in the queue.
    @Test("an answer whose person left while the downloads took it removes no waiting stand of the next person", arguments: [true, false])
    func theDownloadsTakeThePlaceFirst(changes: Bool) async throws {
        try await Self.withFolder { folder, file in
            let id = "answer-sign-in-\(UUID().uuidString)"
            let server = RestoreAsksFirstTests.Server(file: file.path, id: id, position: 45, minutesAgo: 5)
            let database = MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path)
            let book = folder.appendingPathComponent("Downloads", isDirectory: true).appendingPathComponent(id, isDirectory: true)
            try FileManager.default.createDirectory(at: book, withIntermediateDirectories: true)
            try Data(repeating: 7, count: 10).write(to: book.appendingPathComponent("0.m4b"))
            let rows = try await KeyedRowStore<LibraryItemDetail>(connection: try database.connection(), table: .downloadMeta)
            _ = try await rows.apply(previous: [:], current: [id: server.kept])
            let downloads = DownloadManager(documents: folder, database: database)
            await downloads.ensureScanned()
            try #require(downloads.downloadedItemIds.contains(id), "the precondition: the book is a download")

            let storage = RewindStartTests.Waiting()
            let queue = SyncQueue(storage: storage, defaults: AppStorageKeys.store)
            let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true },
                                        downloads: downloads, stats: OwnStats.make())
            model.syncQueue = queue
            defer { model.stop(); ListeningStore.clearBackup(id) }
            ListeningStore.record(id, position: 31, duration: 60, atMs: RestoreAsksFirstTests.ago(10))
            await model.load(item: server.kept, isOfflineFallback: true)
            storage.held[id] = Self.waiting(at: 20, minutesAgo: 20)
            try #require(model.openStandMs != nil && !model.startSourceResolved, "the precondition: the start waits for its answer")

            let answer = Task { await model.reconcileWithServer() }
            for _ in 0..<100_000 where downloads.loadCachedDetail(forItemId: id)?.userMediaProgress?.currentTime != 45 { await Task.yield() }
            try #require(storage.held[id]?.currentTime == 20, "the precondition: the place is still on its way to the disk")
            if changes {
                model.accountReplaced = true
                model.stop()
                storage.held[id] = Self.waiting(at: 12, minutesAgo: 30)
            }
            await answer.value
            #expect(storage.held[id]?.currentTime == (changes ? 12 : nil), "the queue holds \(String(describing: storage.held[id]))")
            if !changes { #expect(model.currentTime == 45, "the server's younger place goes on") }
        }
    }

    /// The same one wait later. Nobody knows yet who signed in, so the title
    /// stays open.
    @Test("an answer whose account was replaced while a waiting stand went does not move the title", arguments: [true, false])
    func theWaitingStandGoesFirst(changes: Bool) async throws {
        try await Self.withFolder { _, file in
            let id = "answer-sign-in-\(UUID().uuidString)"
            let server = RestoreAsksFirstTests.Server(file: file.path, id: id, position: 45, minutesAgo: 5)
            let storage = Told()
            let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            model.syncQueue = SyncQueue(storage: storage, defaults: AppStorageKeys.store)
            defer { model.stop(); ListeningStore.clearBackup(id) }
            var turn = 0
            model.musicAccount = { _ in MusicAccountSwitch.Account(turn: turn) }
            ListeningStore.record(id, position: 31, duration: 60, atMs: RestoreAsksFirstTests.ago(10))
            await model.load(item: server.kept, isOfflineFallback: true)
            storage.held[id] = Self.waiting(at: 20, minutesAgo: 20)
            let began = model.currentTime
            let openMs = try #require(model.openStandMs, "the precondition: the start waits for its answer")
            try #require(abs(began - 45) > 5, "the precondition: the server is at another place")

            var went = false
            storage.onWrite = {
                went = true
                // Far above the counts of the app, which other cases raise.
                if changes { turn = 1_000_000 }
            }
            await model.reconcileWithServer()
            #expect(went, "the precondition: the older waiting stand went")
            #expect(model.currentTime == (changes ? began : 45), "the title stands at \(model.currentTime)")
            #expect(model.startSourceResolved != changes, "the start counts as answered for the wrong person")
            #expect(model.openStandMs == (changes ? openMs : nil))
        }
    }

    @Test("a mark kept on the device does not go into the stock of the one who signed in while it was written",
          arguments: [true, false], [true, false])
    func aMarkOfThePersonBefore(changes: Bool, marks: Bool) async throws {
        try await Self.withFolder { _, file in
            let id = "mark-sign-in-\(UUID().uuidString)"
            let source = Marked(file: file.path)
            let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            model.syncQueue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
            defer { model.stop(); ListeningStore.clearBackup(id) }
            await model.load(item: try await source.fetchItemDetail(itemId: id))
            model.isFinished = !marks
            source.holdsNextWrite = true
            let mark = Task { await model.toggleFinished() }
            await eventually("the mark is on its way") { source.isHeld }
            try #require(source.isHeld, "the precondition: the mark waits at its write")
            if changes {
                model.accountReplaced = true
                model.stop()
                ListeningStore.clearBackup(id)
                ListeningStore.record(id, position: 12, duration: 60, atMs: RestoreAsksFirstTests.ago(30))
            }
            source.release()
            _ = await mark.value
            let stored = ListeningStore.positions()[id]?.first
            #expect(stored == (changes ? 12 : marks ? 60 : 0), "the stock holds \(String(describing: stored))")
        }
    }

    @Test("a pause after the account was replaced puts no place into the rows of the next person", arguments: [true, false])
    func aPauseSaysNoPlace(changes: Bool) async throws {
        try await Self.withFolder { _, file in
            let id = "li_pause-sign-in-\(UUID().uuidString)"
            let source = Marked(file: file.path)
            let known = BookProgress(fraction: 0.5, isFinished: false, lastUpdate: RestoreAsksFirstTests.ago(1), currentTime: 30)
            let library = LibraryViewModel(provider: source, database: OwnDatabase.make())
            library._seedForUITest([LibraryEntry(item: LibraryItem(id: id, media: nil, addedAt: nil), progress: known)])
            let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            model.bookLibrary = library
            defer { model.stop(); ListeningStore.clearBackup(id) }
            var turn = 0
            model.musicAccount = { _ in MusicAccountSwitch.Account(turn: turn) }
            await model.load(item: try await source.fetchItemDetail(itemId: id))
            model.currentTime = 20
            // Far above the counts of the app, which other cases raise.
            if changes { turn = 1_000_000 }
            try #require(model.isOfAnotherAccount == changes && !model.awaitsPlace, "the precondition: the title stays open")
            model.notePlayback("pause", from: "the case")
            #expect(library.knownStand(of: id) == (changes ? 30 : 20), "the list shows \(String(describing: library.knownStand(of: id)))")
        }
    }
}
#endif
