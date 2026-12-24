// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The offline progress queue as rows in `maer.sqlite`, one per title: the
/// queue reads itself back right after every write, and a removed entry
/// does not come back on the next start. Every case runs over a database
/// file and a directory of its own.
@MainActor
struct SyncQueueRowsTests {
    private struct Home {
        let directory: URL
        /// The settings of the case, its own: no server an earlier run left
        /// in the app's settings stamps or judges its entries.
        let defaults: UserDefaults
        var database: MaerDatabase { MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path) }
        func storage() -> SyncQueueRowStorage {
            SyncQueueRowStorage(database: database)
        }
        func rows() throws -> [String: SyncQueue.PendingUpdate] {
            guard let reader = try database.readerNow() else { return [:] }
            return try KeyedRowStore<SyncQueue.PendingUpdate>.loadNow(table: .pendingSync, reader: reader).rows
        }
    }

    private func home() throws -> Home {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("syncqueue-rows-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let defaults = try #require(UserDefaults(suiteName: "syncqueue-rows-\(UUID().uuidString)"))
        return Home(directory: directory, defaults: defaults)
    }

    /// A row as an older build wrote it.
    private nonisolated struct FormerRow: Codable, Equatable, Sendable {
        let currentTime: Double
        let duration: Double
        let isFinished: Bool
        let queuedAt: Double
    }

    @Test("a row without the entry its stand goes over reads as before")
    func aFormerRowReads() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home.directory) }
        let rows = try await KeyedRowStore<FormerRow>(connection: try home.database.connection(), table: .pendingSync)
        _ = try await rows.apply(previous: [:], current: ["a": FormerRow(currentTime: 80, duration: 1_200, isFinished: false, queuedAt: 9_000)])
        let queue = SyncQueue(storage: home.storage(), defaults: home.defaults)
        #expect(queue.pendingUpdate(itemId: "a") == SyncQueue.PendingUpdate(currentTime: 80, duration: 1_200, isFinished: false, queuedAt: 9_000))
    }

    @Test("the entry a stand goes over lies in its row, and the stand that takes its place keeps it")
    func theEntryAStandGoesOver() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home.directory) }
        let entry = SyncRules.DeviceStand(position: 630, atMs: 5_000)
        let queue = SyncQueue(storage: home.storage(), defaults: home.defaults)
        await queue.enqueue(itemId: "a", currentTime: 80, duration: 1_200, isFinished: false, account: nil, goesOver: entry)
        #expect(try home.rows()["a"]?.goesOver == entry)
        let again = SyncQueue(storage: home.storage(), defaults: home.defaults)
        await again.enqueue(itemId: "a", currentTime: 85, duration: 1_200, isFinished: false, account: nil)
        let kept = try home.rows()["a"]
        #expect(kept?.goesOver == entry && kept?.currentTime == 85)
    }

    @Test("a fresh install writes rows; an entry has landed when enqueue returns")
    func freshInstallWritesRows() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home.directory) }
        let storage = home.storage()
        let queue = SyncQueue(storage: storage, defaults: home.defaults)
        #expect(queue.allPending().isEmpty)
        await queue.enqueue(itemId: "a", currentTime: 100, duration: 1000, isFinished: false)
        await queue.enqueue(itemId: "b", currentTime: 5, duration: 50, isFinished: true)
        #expect(queue.hasPendingUpdate(itemId: "a"))
        // The contract: the rows hold the entry the moment the call returns,
        // without waiting on the storage. A kill from here on loses nothing.
        let rows = try home.rows()
        #expect(Set(rows.keys) == ["a", "b"])
        #expect(rows["a"]?.currentTime == 100)
        #expect(rows["b"]?.isFinished == true)

        // A second start reads the rows, values and all.
        let again = SyncQueue(storage: home.storage(), defaults: home.defaults)
        #expect(again.allPending() == queue.allPending())
    }

    @Test("a removed entry leaves the row before the next start could bring it back")
    func aRemovedEntryLeavesTheRows() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home.directory) }
        let storage = home.storage()
        let queue = SyncQueue(storage: storage, defaults: home.defaults)
        await queue.enqueue(itemId: "a", currentTime: 100, duration: 1000, isFinished: false)
        await queue.enqueue(itemId: "b", currentTime: 5, duration: 50, isFinished: true)
        let seen = await queue.pendingUpdate(itemId: "a")
        await queue.remove(itemId: "a", ifStill: seen)
        // Landed when the call returned, like the enqueue.
        #expect(Set(try home.rows().keys) == ["b"], "a sent entry must not be sent again after a restart")
        let again = SyncQueue(storage: home.storage(), defaults: home.defaults)
        #expect(Set(again.allPending().keys) == ["b"])
    }

    /// A server that answers the writes of three titles with 404, 403 and a
    /// passing failure.
    private final class RefusingServer: ProgressSyncAPI {
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            switch itemId {
            case "gone": throw APIError.http(404, "gone")
            case "forbidden": throw APIError.http(403, "forbidden")
            default: throw APIError.http(503, "busy")
            }
        }
    }

    @Test("the queue drops only a title that the server does not know; 403 and a transient error stay")
    func onlyAnAbsentTitleLeavesTheQueue() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home.directory) }
        let queue = SyncQueue(storage: home.storage(), defaults: home.defaults)
        for id in ["gone", "forbidden", "busy"] {
            await queue.enqueue(itemId: id, currentTime: 900, duration: 900, isFinished: true)
        }
        let server = RefusingServer()
        await queue.flush { _ in ProgressTarget(key: "server", client: server) }
        #expect(!queue.hasPendingUpdate(itemId: "gone"), "a title the server does not know is sent again on every flush")
        #expect(queue.hasPendingUpdate(itemId: "forbidden"), "a 403, maybe from in front of the server, lost its entry")
        #expect(queue.hasPendingUpdate(itemId: "busy"), "a passing failure lost its entry")
        #expect(Set(try home.rows().keys) == ["busy", "forbidden"])
    }
}
#endif
