// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// What the library's one rule makes of the harness's books: the books with
/// a stand that is neither finished nor hidden stand in Continue, the
/// finished one does not. The witness asks the rule with the seed's input,
/// so a row that shows fewer on a device is a question about that device's
/// state, not about the rule.
struct ContinueSeedWitnessTests {
    private static func book(_ id: String, _ title: String) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(
            metadata: LibraryItemMetadata(title: title, authorName: "A", narratorName: nil, seriesName: nil,
                                          genres: nil, publishedYear: nil, description: nil),
            duration: 3600, chapters: nil, tracks: nil), addedAt: 0)
    }

    @Test("the rule puts the started books of the seed into Continue Listening, the finished one not")
    func theSeedsStartedBooksStandInContinue() {
        let now = Date().timeIntervalSince1970 * 1000
        let items = [Self.book("seed-book-old", "Seed Book Old"), Self.book("seed-book-3", "Der Leuchtturmwärter"),
                     Self.book("seed-book-4", "Nordlicht"), Self.book("seed-book-6", "Die stille Bibliothek"),
                     Self.book("seed-book-7", "Fernweh")]
        let progress: [String: BookProgress] = [
            "seed-book-old": BookProgress(fraction: 0.4, isFinished: false, lastUpdate: now - 35 * 86_400_000),
            "seed-book-3": BookProgress(fraction: 1, isFinished: true, lastUpdate: now - 2 * 86_400_000),
            "seed-book-4": BookProgress(fraction: 0.6, isFinished: false, lastUpdate: now - 3_600_000,
                                        currentTime: 0.6 * 3600),
            "seed-book-6": BookProgress(fraction: 0.15, isFinished: false, lastUpdate: now - 26 * 3_600_000),
        ]
        let input = LibraryViewModel.RebuildInput(
            items: items, progress: progress, queued: [:], localCache: [],
            seedContinue: [], seedRecent: [], sort: .titel, ascending: true, filter: .alle,
            downloadedIds: [], hiddenMarkers: [:], continueExtras: [])
        let output = LibraryViewModel.computeRebuild(input)
        let ids = Set(output.continueListening.map(\.id))
        #expect(ids == ["seed-book-old", "seed-book-4", "seed-book-6"], "the rule counts \(ids.sorted())")
    }

    @Test("a waiting 0 that the sync discards does not cover the server state: the book stays in Continue Listening")
    func aQueuedZeroTheFlushDropsCoversNothing() {
        let now = Date().timeIntervalSince1970 * 1000
        let progress = ["seed-book-old": BookProgress(fraction: 0.4, isFinished: false,
                                                      lastUpdate: now - 86_400_000)]
        let queued = ["seed-book-old": SyncQueue.PendingUpdate(currentTime: 0, duration: 3600,
                                                               isFinished: false, queuedAt: now)]
        let entry = LibraryViewModel.makeEntry(item: Self.book("seed-book-old", "Seed Book Old"),
                                               progress: progress, queued: queued)
        #expect(entry.progress?.fraction == 0.4)
        let input = LibraryViewModel.RebuildInput(
            items: [Self.book("seed-book-old", "Seed Book Old")], progress: progress, queued: queued,
            localCache: [], seedContinue: [], seedRecent: [], sort: .titel, ascending: true, filter: .alle,
            downloadedIds: [], hiddenMarkers: [:], continueExtras: [])
        #expect(LibraryViewModel.computeRebuild(input).continueListening.map(\.id) == ["seed-book-old"])
        // A queued state ahead of the server still shows over it.
        let ahead = ["seed-book-old": SyncQueue.PendingUpdate(currentTime: 2000, duration: 3600,
                                                              isFinished: false, queuedAt: now)]
        let shown = LibraryViewModel.makeEntry(item: Self.book("seed-book-old", "Seed Book Old"),
                                               progress: progress, queued: ahead)
        #expect(shown.progress?.currentTime == 2000)
    }

    /// A queue in memory, for one pass.
    private final class Waiting: SyncQueueStorage {
        var dict: [String: SyncQueue.PendingUpdate]
        init(_ dict: [String: SyncQueue.PendingUpdate]) { self.dict = dict }
        func load() -> [String: SyncQueue.PendingUpdate] { dict }
        func save(_ pending: [String: SyncQueue.PendingUpdate]) { dict = pending }
        func awaitPendingWrites() async {}
        let startReadFailed = false
    }

    /// The server of the case: one title at 1440 of 3600 seconds.
    @MainActor
    private final class Host: ProgressSyncAPI {
        let progress: [String: BookProgress]
        var written: [Double] = []
        init(_ progress: [String: BookProgress]) { self.progress = progress }
        func fetchAllProgress() async throws -> [String: BookProgress] { progress }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws { written.append(currentTime) }
    }

    @Test("a waiting stand is shown exactly when the sync sends it", .ownStores,
          arguments: [(0.0, false), (1430.0, false), (1436.0, true), (2000.0, true)])
    @MainActor
    func flushAndDisplayAskTheOneRule(waiting: Double, goesOut: Bool) async {
        let id = "seed-book-old"
        let now = Date().timeIntervalSince1970 * 1000
        let progress = [id: BookProgress(fraction: 0.4, isFinished: false, lastUpdate: now - 86_400_000)]
        let queued = [id: SyncQueue.PendingUpdate(currentTime: waiting, duration: 3600, isFinished: false, queuedAt: now)]
        let host = Host(progress)
        let queue = SyncQueue(storage: Waiting(queued), defaults: AppStorageKeys.store)
        await queue.flush { _ in ProgressTarget(key: "abs", client: host) }
        #expect(host.written == (goesOut ? [waiting] : []), "the sync sent \(host.written)")
        let shown = LibraryViewModel.makeEntry(item: Self.book(id, "Seed Book Old"), progress: progress, queued: queued)
        #expect((shown.progress?.currentTime == waiting) == goesOut, "the row shows \(String(describing: shown.progress))")
    }

    @Test("a jump back that waits is shown while the server still holds the place this device sent before it", .ownStores)
    @MainActor
    func aWaitingJumpBackIsShown() async {
        let id = "seed-book-old"
        let now = Date().timeIntervalSince1970 * 1000
        ListeningStore.noteFlushed(id, position: 1440, atMs: now - 60_000)
        let progress = [id: BookProgress(fraction: 0.4, isFinished: false, lastUpdate: now - 50_000, currentTime: 1440)]
        let queued = [id: SyncQueue.PendingUpdate(currentTime: 100, duration: 3600, isFinished: false, queuedAt: now)]
        let shown = LibraryViewModel.makeEntry(item: Self.book(id, "Seed Book Old"), progress: progress, queued: queued)
        #expect(shown.progress?.currentTime == 100, "the row shows \(String(describing: shown.progress))")
        let host = Host(progress)
        let queue = SyncQueue(storage: Waiting(queued), defaults: AppStorageKeys.store)
        await queue.flush { _ in ProgressTarget(key: "abs", client: host) }
        #expect(host.written == [100], "the sync sent \(host.written)")
    }
}
#endif
