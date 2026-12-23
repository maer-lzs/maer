// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// Package 5b: what reads wrong or says nothing, and the twins of the
/// storage that hold one rule in two places.
@Suite(.serialized)
struct StorageTwinsTests {
    /// Point 12: `all()` counts and says a row that does not read,
    /// `allFlushed()` left it out in silence.
    @Test("point 12: the flushed stands count a row that does not read and carry the count back")
    func theFlushedRowsCountWhatDoesNotRead() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("flushed-\(UUID().uuidString).sqlite").path
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) } }
        let connection = try SQLiteConnection(path: path)
        let store = try await StandStore(connection: connection)
        try await store.upsertFlushed(itemId: "rss:a", entry: [10, 1])
        _ = try await connection.run("INSERT INTO stand_flushed (item_id, position, flushed_at_ms) VALUES (?, ?, ?)",
                                           [.text("rss:bad"), .text("x"), .integer(2)])
        let read = try await store.allFlushedCounted()
        #expect(read.rows.keys.sorted() == ["rss:a"], "the precondition: the readable row reads")
        #expect(read.skipped == 1, "a flushed row that does not read is not counted")
    }

    /// Point 16: the finished move of the carrier rows cleared the defaults
    /// on the main thread (measured: 108 ms median for 200 blobs). The
    /// start of the move stays there, it lays the blobs into memory at once
    /// (6.7 ms median).
    @Test("point 16: the finished move of the carrier rows clears the defaults off the main thread", .timeLimit(.minutes(1)))
    @MainActor
    func theFinishedMoveClearsOffTheMain() async throws {
        let tag = UUID().uuidString
        let owner = "zzTwinOwner\(tag)", moved = "zzTwinMoved\(tag)"
        let defaults = UserDefaults.standard
        defer { for key in [owner, moved] { defaults.removeObject(forKey: key) } }
        let spec = CarrierRowsSpec(table: "carrier_stand", label: "ZZTWIN", legacyOwners: [owner], legacyScopedOwners: [],
                                   legacyTokens: [], legacyScopedVersions: [], movedKey: moved)
        defaults.set(try JSONEncoder().encode(["rss:a": [10.0, 1_000]]), forKey: owner)
        // The settings call an observer on the thread that changes them.
        let watcher = KeyWatcher(owner)
        defer { watcher.stop() }
        let rows = CarrierRows<[Double]>(spec: spec, database: OwnDatabase.make(), defaults: defaults)
        #expect(rows.rows(owner) == ["rss:a": [10.0, 1_000]], "the precondition: the blob moved into the rows")
        await rows.awaitPendingWrites()
        #expect(defaults.object(forKey: owner) == nil, "the finished move leaves the old key")
        #expect(!watcher.removals.isEmpty && !watcher.removals.contains(true), "the finished move clears the defaults on the main thread")
    }

    /// Writes down, for each removal of one key of the standard settings,
    /// whether it happened on the main thread.
    private nonisolated final class KeyWatcher: NSObject, Sendable {
        private let key: String
        private let seen = Mutex<[Bool]>([])

        init(_ key: String) {
            self.key = key
            super.init()
            UserDefaults.standard.addObserver(self, forKeyPath: key, options: [.new], context: nil)
        }

        var removals: [Bool] { seen.withLock { $0 } }

        func stop() { UserDefaults.standard.removeObserver(self, forKeyPath: key) }

        override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                                   change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
            guard UserDefaults.standard.object(forKey: key) == nil else { return }
            let onMain = Thread.isMainThread
            seen.withLock { $0.append(onMain) }
        }
    }
}
#endif
