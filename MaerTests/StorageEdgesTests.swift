// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Package 5, points 9 and 10: an empty blob bound as NULL, and the rows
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

    @Test("point 10: the rows are settled at the app's ends under a background task", .needsTheSources)
    func theRowsSettleUnderABackgroundTask() throws {
        let app = try FetchAnswerTests.squeezedSource("Sources/MaerApp.swift")
        let start = try #require(app.range(of: "static func settleRows("), "settleRows is gone, the witness measures nothing")
        let body = app[start.upperBound...].prefix(600)
        #expect(body.contains("SystemBackgroundWork.app.begin("), "the rows are settled without time from the system: \(body.prefix(300))")
    }
}
#endif
