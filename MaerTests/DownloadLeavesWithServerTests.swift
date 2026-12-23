// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A download held (paused or running) for a server that is left goes with
/// it: resumed, it asked the shared source, which by then speaks to the new
/// server, for the old server's paths.
struct DownloadLeavesWithServerTests {
    @Test("the held downloads of the leaving server end; the others stay")
    func heldOfTheLeavingServer() {
        let held = ["li_old-book", "subsonic:album:7", "li_other-book", "rss:feed:ep"]
        #expect(DownloadManager.heldOfLeaving(held, owns: ItemNamespace.isAudiobookshelf).sorted()
                == ["li_old-book", "li_other-book"])
        #expect(DownloadManager.heldOfLeaving([], owns: { _ in true }).isEmpty)
    }

    @Test("leaving a server ends its held downloads, paused and running, through the one door every leaving takes; another source's stays",
          .ownStores)
    @MainActor
    func leavingEndsTheHeldDownloads() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let downloads = DownloadManager(documents: folder.url, database: folder.database())
        await downloads.ensureScanned()
        let source = MockProvider()
        // Ids no title of the host carries, so the widget's rows keep theirs.
        let family = "li_leave-\(UUID().uuidString)"
        let paused = family + "-a", running = family + "-b", other = "rss:feed:\(UUID().uuidString)"
        downloads._testHoldAsPaused(TrackFileSizeTests.book(paused, path: "a.mp3", size: 10), provider: source)
        let task = URLSession.shared.downloadTask(with: URL(string: "http://127.0.0.1:9/b.mp3")!)
        downloads._testHoldAsDownloading(TrackFileSizeTests.book(running, path: "b.mp3", size: 10), provider: source, task: task)
        downloads._testHoldAsPaused(TrackFileSizeTests.book(other, path: "c.mp3", size: 10), provider: source)

        let covers = ImageCache(root: folder.url.appendingPathComponent("covers"))
        await Artwork.$testTiers.withValue(covers) {
            await ServerLeaving.forget({ $0.hasPrefix(family) }, covers: .audiobookshelf,
                                       player: CoordinatorRig.make(provider: source), downloads: downloads)
        }
        #expect(downloads.phase[paused] == nil, "the paused download of the left server stands")
        #expect(downloads.resumeDownload(itemId: paused) == nil, "it can still be resumed")
        #expect(task.state == .canceling || task.state == .completed, "the running transfer goes on: \(task.state.rawValue)")
        #expect(downloads.phase[other] == .paused(0), "a download of another source went with it")
    }
}
#endif
