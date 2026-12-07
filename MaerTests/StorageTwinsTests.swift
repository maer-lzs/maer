// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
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

    /// Point 13: the hand-over of the listen history and of the listen log
    /// is one rule written twice.
    @Test("point 13: the listen history and the listen log hold no twin of the hand-over", .needsTheSources)
    func theHandOverIsOne() throws {
        let history = try FetchAnswerTests.squeezedSource("Sources/Storage/ListenHistory.swift")
        let log = try FetchAnswerTests.squeezedSource("Sources/Storage/PodcastListenLog.swift")
        let twins = ["func follow(owner scope: String", "func followAtStart(", "private func followIfHeld(",
                     "private func waitsForHandOver(", "private func handOver(to scope", "private func replace(with"]
            .filter { history.contains($0) && log.contains($0) }
        #expect(twins.isEmpty, "twins of the hand-over: \(twins)")
    }

    /// Point 14: the insert of a stand row and of a flushed row stands once.
    @Test("point 14: the insert of each stand table stands once", .needsTheSources)
    func eachInsertStandsOnce() throws {
        var counts: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let text = try SourceTree.text(file)
            for table in ["INSERT INTO stand (", "INSERT INTO stand_flushed ("] {
                counts[table, default: 0] += text.components(separatedBy: table).count - 1
            }
        }
        #expect(counts == ["INSERT INTO stand (": 1, "INSERT INTO stand_flushed (": 1], "\(counts)")
    }

    /// Point 16: the finished move of the carrier rows cleared the defaults
    /// on the main thread (measured: 108 ms median for 200 blobs). The
    /// start of the move stays there, it lays the blobs into memory at once
    /// (6.7 ms median).
    @Test("point 16: the finished move of the carrier rows clears the defaults off the main thread", .needsTheSources)
    func theFinishedMoveClearsOffTheMain() throws {
        let rows = try FetchAnswerTests.squeezedSource("Sources/Storage/CarrierRows.swift")
        let finish = try #require(rows.range(of: "private func finishMove("), "the move is gone, the witness measures nothing")
        let body = rows[finish.upperBound...].prefix(500)
        #expect(!body.contains("dictionaryRepresentation()") && !body.contains("removeObject("),
                "the finished move clears the defaults on the main thread")
        #expect(body.contains("Self.clearOffMain(") && rows.contains("@concurrent private nonisolated static func clearOffMain("),
                "the finished move does not leave the main thread")
    }
}
#endif
