// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// An empty blob bound as NULL, and the rows
/// settled at the app's ends without time from the system.
@Suite(.serialized)
struct StorageEdgesTests {
    @Test("point 9: an empty blob is bound as an empty blob, not as NULL, and reads back empty")
    func anEmptyBlobIsNoNull() async throws {
        let connection = try SQLiteConnection(path: ":memory:")
        try await connection.execute("CREATE TABLE t (k TEXT PRIMARY KEY, p BLOB NOT NULL)")
        await #expect(throws: Never.self, "an empty blob broke NOT NULL") {
            _ = try await connection.run("INSERT INTO t (k, p) VALUES (?, ?)", [.text("k"), .blob(Data())])
        }
        let rows = try await connection.query("SELECT p FROM t WHERE k = 'k'")
        #expect(rows.first?["p"] == .blob(Data()), "the empty blob did not read back empty: \(rows)")
    }

    @Test("point 3: a file whose size cannot be read is no fresh install; an empty file is, a filled one is read")
    func anUnreadSizeIsNoFreshInstall() throws {
        #expect(throws: (any Error).self, "a size that could not be read reads as a fresh install") {
            _ = try MaerDatabase.readerNeeded(size: nil)
        }
        #expect(try MaerDatabase.readerNeeded(size: 0) == false)
        #expect(try MaerDatabase.readerNeeded(size: 4096) == true)
    }

    /// The time is asked for at once, in the same step as the end of the
    /// app, and given back only when a write that was under way has landed.
    @Test("point 10: the rows are settled at the app's ends under a background task", .timeLimit(.minutes(1)))
    @MainActor
    func theRowsSettleUnderABackgroundTask() async throws {
        let time = BulkImportTests.FakeWork()
        let database = OwnDatabase.make()
        let history = ListenHistory(database: database, identity: { nil })
        history.noteHeard(id: "book", family: .book, title: "Buch", subtitle: "")
        MaerApp.settleRows(under: time)
        #expect(time.begun == 1, "the rows are settled without time from the system")
        #expect(time.ended == 0, "the time is given back before the rows landed")
        await eventually("the time is given back", within: .seconds(30)) { time.ended == 1 }
        #expect(ListenHistory(database: database, identity: { nil }).history(.book).map(\.id) == ["book"],
                "the time was given back before the write landed")
    }
}
#endif
