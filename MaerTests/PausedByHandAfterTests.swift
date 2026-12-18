// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// After a start the phase of a paused download is gone, so the page offers
/// „Download“ again, not „Resume“. A start by hand and a finished download
/// end the pause; a download an automatism starts does not.
@MainActor
struct PausedByHandAfterTests {
    private static func manager(in directory: URL) async -> DownloadManager {
        let database = MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path)
        let manager = DownloadManager(documents: directory, database: database)
        await manager.ensureScanned()
        return manager
    }

    private func folder(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("a finished download ends the pause: the record goes")
    func aFinishedDownloadEndsThePause() async throws {
        let kept = DownloadManager.pausedByHand
        defer { DownloadManager.pausedByHand = kept }
        let directory = folder("paused-finished")
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = try TrackFileSizeTests.FixedAnswerHost(head: TrackFileSizeTests.withLength(20_000),
                                                          body: TrackFileSizeTests.audioBytes(20_000))
        try await host.start()
        defer { host.stop() }
        let manager = await Self.manager(in: directory)
        let id = "paused-finished-\(UUID().uuidString)"
        DownloadManager.pausedByHand.insert(id)
        await manager.download(item: TrackFileSizeTests.book(id, path: host.url.absoluteString, size: 20_000),
                               provider: TrackFileSizeTests.SizedProvider(original: true), kind: nil)
        #expect(manager.isDeletableDownload(itemId: id), "the precondition: the download finished")
        #expect(!DownloadManager.pausedByHand.contains(id), "the finished download left its record")
    }

    @Test("a start by hand ends the pause, also when the download fails; an automatism's failed start keeps it")
    func aStartByHandEndsThePause() async throws {
        let kept = DownloadManager.pausedByHand
        defer { DownloadManager.pausedByHand = kept }
        let directory = folder("paused-by-hand-start")
        defer { try? FileManager.default.removeItem(at: directory) }
        let missing = "HTTP/1.1 404 Not Found\r\nContent-Type: text/plain\r\nContent-Length: 9\r\nConnection: close\r\n\r\n"
        let host = try TrackFileSizeTests.FixedAnswerHost(head: missing, body: Data("not found".utf8))
        try await host.start()
        defer { host.stop() }
        let manager = await Self.manager(in: directory)
        let byHand = "paused-hand-\(UUID().uuidString)"
        let byRun = "paused-run-\(UUID().uuidString)"
        DownloadManager.pausedByHand.formUnion([byHand, byRun])
        await manager.downloadByHand(item: TrackFileSizeTests.book(byHand, path: host.url.absoluteString, size: 9),
                                     provider: TrackFileSizeTests.SizedProvider(original: true), kind: nil)
        #expect(!DownloadManager.pausedByHand.contains(byHand), "the start by hand left the record")
        await manager.download(item: TrackFileSizeTests.book(byRun, path: host.url.absoluteString, size: 9),
                               provider: TrackFileSizeTests.SizedProvider(original: true), kind: nil)
        #expect(DownloadManager.pausedByHand.contains(byRun), "an automatism's start took the pause away")
    }

    @Test("a button's start ends the pause also when the fetch of the details fails, and says the failure")
    func aButtonEndsThePauseWhenTheFetchFails() async throws {
        let kept = DownloadManager.pausedByHand
        defer { DownloadManager.pausedByHand = kept }
        let directory = folder("paused-fetch-fails")
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = await Self.manager(in: directory)
        let id = "paused-fetch-\(UUID().uuidString)"
        DownloadManager.pausedByHand.insert(id)
        // The fetch of this source throws, as offline does.
        await manager.startDownload(itemId: id, kind: .podcasts,
                                    provider: TrackFileSizeTests.SizedProvider(original: true))
        #expect(!DownloadManager.pausedByHand.contains(id), "the button left the pause standing")
        guard case .failed = manager.phase[id] else {
            Issue.record("the failed fetch says nothing: \(String(describing: manager.phase[id]))")
            return
        }
    }

    @Test("after a start by hand the run takes its own episode as it does today")
    func theRunAfterAStartByHand() {
        #expect(PodcastAutoDownloadRules.takes(hasPhase: true, partial: true, begunByRun: true, pausedByHand: false, failedByHand: false),
                "its own episode, no longer paused")
        #expect(!PodcastAutoDownloadRules.takes(hasPhase: true, partial: true, begunByRun: false, pausedByHand: false, failedByHand: false),
                "a download by hand stays the person's")
    }

    @Test("every button that starts a download goes the way by hand", .needsTheSources)
    func theButtonsStartByHand() throws {
        let manager = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/DownloadManager.swift"))
        let start = try #require(manager.range(of: "    func startDownload(itemId: String, kind: DownloadKind, provider: (any AudioProvider)? = nil) async {"))
        let end = try #require(manager[start.upperBound...].range(of: "\n    }\n"))
        #expect(manager[start.upperBound..<end.lowerBound].contains("downloadByHand(item:"), "the button's start keeps the pause")
        for file in ["Sources/Views/BookDetailScreen.swift", "Sources/Views/Music/MusicAlbumView.swift"] {
            let text = try SourceTree.text(SourceTree.root.appendingPathComponent(file))
            #expect(text.contains("downloadManager.downloadByHand(item: detail"), "\(file) starts its download as an automatism")
            #expect(!text.contains("downloadManager.download(item: detail"), "\(file) keeps an automatism's start")
        }
    }

    // MARK: - The mark of a download by hand that failed

    @Test("a download by hand that fails leaves its mark, by the button offline and by a refused file; a failed start of the run leaves none")
    func aFailureByHandIsMarked() async throws {
        let kept = DownloadManager.failedByHand
        defer { DownloadManager.failedByHand = kept }
        let directory = folder("failed-by-hand")
        defer { try? FileManager.default.removeItem(at: directory) }
        let missing = "HTTP/1.1 404 Not Found\r\nContent-Type: text/plain\r\nContent-Length: 9\r\nConnection: close\r\n\r\n"
        let host = try TrackFileSizeTests.FixedAnswerHost(head: missing, body: Data("not found".utf8))
        try await host.start()
        defer { host.stop() }
        let manager = await Self.manager(in: directory)
        let button = "failed-button-\(UUID().uuidString)"
        let byHand = "failed-hand-\(UUID().uuidString)"
        let byRun = "failed-run-\(UUID().uuidString)"
        // The fetch of this source throws, as offline does.
        await manager.startDownload(itemId: button, kind: .podcasts,
                                    provider: TrackFileSizeTests.SizedProvider(original: true))
        #expect(DownloadManager.failedByHand.contains(button), "the button's failure left no mark")
        await manager.downloadByHand(item: TrackFileSizeTests.book(byHand, path: host.url.absoluteString, size: 9),
                                     provider: TrackFileSizeTests.SizedProvider(original: true), kind: nil)
        #expect(DownloadManager.failedByHand.contains(byHand), "a refused download by hand left no mark")
        await manager.download(item: TrackFileSizeTests.book(byRun, path: host.url.absoluteString, size: 9),
                               provider: TrackFileSizeTests.SizedProvider(original: true), kind: nil)
        #expect(!DownloadManager.failedByHand.contains(byRun), "the run's own failure was marked as by hand")
    }

    @Test("the mark goes with a finished download, a new start, a pause, a cancel and a delete")
    func theMarkGoes() async throws {
        let kept = DownloadManager.failedByHand
        defer { DownloadManager.failedByHand = kept }
        let directory = folder("failed-mark-goes")
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = try TrackFileSizeTests.FixedAnswerHost(head: TrackFileSizeTests.withLength(20_000),
                                                          body: TrackFileSizeTests.audioBytes(20_000))
        try await host.start()
        defer { host.stop() }
        let manager = await Self.manager(in: directory)
        let finished = "mark-finished-\(UUID().uuidString)"
        let started = "mark-started-\(UUID().uuidString)"
        let paused = "mark-paused-\(UUID().uuidString)"
        let cancelled = "mark-cancelled-\(UUID().uuidString)"
        let deleted = "mark-deleted-\(UUID().uuidString)"
        DownloadManager.failedByHand.formUnion([finished, started, paused, cancelled, deleted])
        await manager.download(item: TrackFileSizeTests.book(finished, path: host.url.absoluteString, size: 20_000),
                               provider: TrackFileSizeTests.SizedProvider(original: true), kind: nil)
        #expect(!DownloadManager.failedByHand.contains(finished), "a finished download kept the mark")
        let missing = "HTTP/1.1 404 Not Found\r\nContent-Type: text/plain\r\nContent-Length: 9\r\nConnection: close\r\n\r\n"
        let refusing = try TrackFileSizeTests.FixedAnswerHost(head: missing, body: Data("not found".utf8))
        try await refusing.start()
        defer { refusing.stop() }
        // A new start of the run: the old failure is over, and the run's own
        // failure is no failure by hand.
        await manager.download(item: TrackFileSizeTests.book(started, path: refusing.url.absoluteString, size: 9),
                               provider: TrackFileSizeTests.SizedProvider(original: true), kind: nil)
        #expect(!DownloadManager.failedByHand.contains(started), "a new start kept the mark")
        manager._testHoldAsDownloading(TrackFileSizeTests.book(paused, path: "\(paused).mp3", size: 10), provider: nil)
        DownloadManager.failedByHand.insert(paused)
        manager.pauseDownload(itemId: paused)
        #expect(!DownloadManager.failedByHand.contains(paused), "a pause kept the mark")
        manager.cancelDownload(itemId: cancelled)
        #expect(!DownloadManager.failedByHand.contains(cancelled), "a cancel kept the mark")
        manager.deleteDownload(itemId: deleted)
        #expect(!DownloadManager.failedByHand.contains(deleted), "a delete kept the mark")
    }

    @Test("every way by hand notes its outcome, so a failure leaves the mark", .needsTheSources)
    func everyWayByHandNotesItsOutcome() throws {
        let manager = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/DownloadManager.swift"))
        for head in ["    func downloadByHand(item: LibraryItemDetail, provider: any AudioProvider, kind: DownloadKind?) async -> Bool {",
                     "    func startDownload(itemId: String, kind: DownloadKind, provider: (any AudioProvider)? = nil) async {",
                     "    func resumeDownload(itemId: String) -> Task<Void, Never>? {"] {
            let start = try #require(manager.range(of: head), "missing: \(head)")
            let end = try #require(manager[start.upperBound...].range(of: "\n    }\n"))
            #expect(manager[start.upperBound..<end.lowerBound].contains("noteOutcomeByHand("), "a way by hand notes no outcome: \(head)")
        }
    }
}
#endif
