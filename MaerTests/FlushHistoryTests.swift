// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The history of the sync names a pass of the progress queue only when it
/// reached a server: a pass whose every fetch failed stood in the history
/// as a clean pass, and the diagnostics said the progress sync ran.
struct FlushHistoryTests {
    @Test("the rule: a pass reached a server when at least one server answered its fetch")
    func theRule() {
        #expect(!SyncQueue.reachedServer(answered: 0))
        #expect(SyncQueue.reachedServer(answered: 1))
        #expect(SyncQueue.reachedServer(answered: 3))
    }

    /// A queue in memory, for one pass.
    private final class Waiting: SyncQueueStorage {
        var dict: [String: SyncQueue.PendingUpdate]
        init(_ ids: [String]) {
            dict = Dictionary(uniqueKeysWithValues: ids.map {
                ($0, SyncQueue.PendingUpdate(currentTime: 50, duration: 100, isFinished: false, queuedAt: 1))
            })
        }
        func load() -> [String: SyncQueue.PendingUpdate] { dict }
        func save(_ pending: [String: SyncQueue.PendingUpdate]) { dict = pending }
        func awaitPendingWrites() async {}
        let startReadFailed = false
    }

    /// A server that answers or is down.
    @MainActor
    private final class Host: ProgressSyncAPI {
        let answers: Bool
        init(answers: Bool) { self.answers = answers }
        func fetchAllProgress() async throws -> [String: BookProgress] {
            guard answers else { throw URLError(.cannotConnectToHost) }
            return [:]
        }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
    }

    @Test("a pass stands in the history once for the server it reached, and not for the one that was down", .ownStores)
    @MainActor
    func thePassAsksTheRule() async {
        let history = ListeningStatsSyncTests.RecordingHistory()
        let up = Host(answers: true), down = Host(answers: false)
        let both = SyncQueue(storage: Waiting(["jf:one", "sub:two"]), defaults: AppStorageKeys.store)
        both.history = { history }
        await both.flush { $0.hasPrefix("jf:") ? ProgressTarget(key: "jf", client: up) : ProgressTarget(key: "sub", client: down) }
        #expect(history.entries.count == 1, "the pass names \(history.entries.count) servers")
        #expect(history.entries.first?.service == .absProgress)

        let unheard = ListeningStatsSyncTests.RecordingHistory()
        let none = SyncQueue(storage: Waiting(["jf:one"]), defaults: AppStorageKeys.store)
        none.history = { unheard }
        await none.flush { _ in ProgressTarget(key: "jf", client: down) }
        #expect(unheard.entries.isEmpty && unheard.lastChecked.isEmpty, "a pass that reached no server stands as a clean one")
    }
}
#endif
