// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import os
@testable import Maer

/// The end of a loaded track is reported: through the rule, with its own
/// reason that lifts the step of one percent; nothing goes out when nothing
/// loads, when the size is unknown, or when the fraction is the one shown.
@MainActor
@Suite(.serialized)
struct TrackEndPublishTests {
    @Test("at the end of a track the rule reports the fraction without the step")
    func theTrackEndLiftsTheStep() {
        #expect(ProgressPublishRule.outcome(current: 0.33, lastPublished: 0.33, fraction: 1.0 / 3, trackEnd: true)
                == .fraction(1.0 / 3))
    }

    @Test("at the end of a track the fraction already shown is not reported again")
    func theSameFractionIsSkipped() {
        #expect(ProgressPublishRule.outcome(current: 1.0 / 3, lastPublished: 1.0 / 3, fraction: 1.0 / 3, trackEnd: true)
                == .skip)
    }

    @Test("at the end of a track an unknown size stays unknown")
    func anUnknownSizeStaysUnknownAtTheEndOfATrack() {
        #expect(ProgressPublishRule.outcome(current: -1, lastPublished: nil, fraction: 1.0 / 3, trackEnd: true) == .skip)
        #expect(ProgressPublishRule.outcome(current: -1, lastPublished: 0.2, fraction: 1.0 / 3, trackEnd: true) == .skip)
    }

    @Test("after a pause or an abort the end of a track reports no download")
    func nothingLoadingReportsNothing() {
        #expect(ProgressPublishRule.outcome(current: nil, lastPublished: 0.3, fraction: 1.0 / 3, trackEnd: true) == .skip)
    }

    @Test("without the reason the step still holds")
    func withoutTheReasonTheStepStillHolds() {
        #expect(ProgressPublishRule.outcome(current: 0.33, lastPublished: 0.33, fraction: 1.0 / 3) == .skip)
    }

    @Test("through the download path: when the second track is asked for, the ring stands exactly on a third")
    func theRingStandsOnAThirdWhenTheSecondTrackIsAskedFor() async throws {
        let body = TrackFileSizeTests.audioBytes(100_000)
        let host = try DownloadSilenceTests.Host { head in
            if head.hasPrefix("GET /t0") {
                // All but the last byte, then that one: whatever went out
                // last, the end of the track is less than the step above it.
                return .withTail(head: "HTTP/1.1 200 OK\r\nContent-Type: audio/mpeg\r\nContent-Length: 100000\r\nConnection: close\r\n\r\n",
                                 body: body, tail: 1, gap: 0.5)
            }
            return .silent
        }
        try await host.start()
        defer { host.stop() }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("track-end-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let itemId = "track-end-\(UUID().uuidString)"
        let manager = DownloadManager(documents: directory,
                                      database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path))
        await manager.ensureScanned()
        let tracks = (0..<3).map { index in
            ABSAudioTrack(index: index, startOffset: Double(index), duration: 1,
                          contentUrl: host.url("t\(index).mp3").absoluteString, metadata: ABSFileMetadata(size: 100_000))
        }
        let book = LibraryItemDetail(id: itemId,
                                     media: LibraryItemMedia(metadata: nil, duration: 3, chapters: nil, tracks: tracks),
                                     userMediaProgress: nil)
        let provider = TrackFileSizeTests.SizedProvider(original: true)
        let ended = OSAllocatedUnfairLock(initialState: false)
        let run = Task {
            await manager.download(item: book, provider: provider, kind: nil)
            ended.withLock { $0 = true }
        }
        // Whatever the case ends with, no transfer goes on after it.
        defer { manager.cancelDownload(itemId: itemId) }
        // No time of its own: the system's process loads the file and can
        // stand still for a while. A download that gets nothing more ends by
        // itself (`DownloadSilence`), and the wait with it.
        while host.ranges.withLock({ $0.count }) < 2, !ended.withLock({ $0 }) {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(host.ranges.withLock { $0.count } >= 2, "the download ended before the second track was asked for: \(String(describing: manager.phase[itemId]))")
        let shown = manager.phase[itemId]
        manager.cancelDownload(itemId: itemId)
        await run.value
        #expect(shown == .downloading(1.0 / 3), "the ring stood at \(String(describing: shown)) when the second track was asked for")
    }
}
#endif
