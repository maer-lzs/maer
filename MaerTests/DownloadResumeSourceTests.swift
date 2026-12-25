// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A paused download belongs to the source it began with: a resume asks
/// that source for its tracks, whichever download started in between.
@MainActor
struct DownloadResumeSourceTests {
    /// A source that notes which track it was asked for and names no
    /// address, so nothing goes out.
    final class NotingSource: AudioProvider {
        private(set) var asked: [String] = []
        var providerId: String { "noting" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [.downloadable] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw NSError(domain: "noting", code: 404) }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? {
            asked.append(contentPath)
            return nil
        }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    private static func manager(in directory: URL) async -> DownloadManager {
        let database = MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path)
        let manager = DownloadManager(documents: directory, database: database)
        await manager.ensureScanned()
        return manager
    }

    @Test("a paused download is resumed with the source it began with, even if another download began in between")
    func aResumeAsksTheSourceTheDownloadBeganWith() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("resume-source-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = await Self.manager(in: directory)
        let own = NotingSource()
        let other = NotingSource()
        let book = "resume-book-\(UUID().uuidString)"
        let album = "resume-album-\(UUID().uuidString)"
        manager._testHoldAsPaused(TrackFileSizeTests.book(book, path: "book.mp3", size: 10), provider: own)

        await manager.download(item: TrackFileSizeTests.book(album, path: "album.mp3", size: 10), provider: other, kind: nil)
        #expect(other.asked == ["album.mp3"], "the other download asked its own source: \(other.asked)")

        let resumed = try #require(manager.resumeDownload(itemId: book), "the pause was not taken up")
        await resumed.value
        #expect(own.asked == ["book.mp3"], "the resume did not ask the source the download began with: \(own.asked)")
        #expect(other.asked == ["album.mp3"], "the resume asked the source of the download that started last: \(other.asked)")
    }

    @Test("if the source of a paused download is gone, the resume says so and does not stay paused")
    func aResumeWithoutItsSourceSaysSo() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("resume-gone-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = await Self.manager(in: directory)
        let book = "resume-book-\(UUID().uuidString)"
        manager._testHoldAsPaused(TrackFileSizeTests.book(book, path: "book.mp3", size: 10), provider: nil)
        #expect(manager.phase[book] == .paused(0))

        manager.resumeDownload(itemId: book)
        #expect(manager.phase[book] == .failed(String(localized: "Not available on this device: the source is not set up here")),
                "the title stays paused without a way on: \(String(describing: manager.phase[book]))")
    }

    /// The resume clears the pause and starts the download in a task of its
    /// own; a server left before that task runs cancels a control with no
    /// transfer yet. The start takes that cancel over instead of replacing
    /// the control and asking the old source.
    @Test("a server left between a resume and its start ends the download; the start asks nothing")
    func aLeaveBetweenResumeAndStartEndsTheDownload() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("resume-leave-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = await Self.manager(in: directory)
        let own = NotingSource()
        let book = "resume-book-\(UUID().uuidString)"
        manager._testHoldAsPaused(TrackFileSizeTests.book(book, path: "book.mp3", size: 10), provider: own)

        let resumed = try #require(manager.resumeDownload(itemId: book), "the pause was not taken up")
        manager.forgetHeld(ownedBy: { $0 == book })
        await resumed.value
        #expect(own.asked.isEmpty, "the start asked the source of the left server: \(own.asked)")
        #expect(manager.phase[book] == nil, "the title stands as \(String(describing: manager.phase[book]))")
        #expect(!manager.isDownloading(itemId: book))
    }

    /// The fetch of the details fails beside the transfer that runs: the
    /// title says failed while its transfer goes on.
    @Test("a cancel stops a transfer that still runs behind a failure", .ownStores)
    func aCancelStopsTheTransferBehindAFailure() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("failed-running-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = await Self.manager(in: directory)
        let source = NotingSource()
        let id = "failed-running-\(UUID().uuidString)"
        let address = try #require(URL(string: "https://example.invalid/\(id).mp3"))
        let task = URLSession(configuration: .ephemeral).downloadTask(with: address)
        manager._testHoldAsDownloading(TrackFileSizeTests.book(id, path: "book.mp3", size: 10), provider: source, task: task)
        await manager.startDownload(itemId: id, kind: .audiobooks, provider: source)
        guard case .failed = manager.phase[id] else {
            Issue.record("the precondition: the details were not read, not \(String(describing: manager.phase[id]))")
            return
        }
        manager.cancelDownload(itemId: id)
        #expect(task.state != .suspended, "the transfer behind the failure was left to run")
    }
}
#endif
