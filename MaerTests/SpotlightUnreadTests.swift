// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Before the library has a stock, the rows say nothing; Spotlight must
/// not read that as an empty library and empty its index.
struct SpotlightUnreadTests {
    @Test("no rows and rows without a stock give no reading, rows with an empty stock an empty library")
    func theRowsWithoutAStockGiveNoReading() async throws {
        #expect(await BookQuery.read(rows: nil) == nil, "no rows are read as an empty library")
        let rows = try await LibraryRowStore(connection: try SQLiteConnection(path: ":memory:"))
        #expect(await BookQuery.read(rows: rows) == nil, "the rows' reading makes an empty library of no stock")
        _ = try await rows.replaceAll(LibraryDiskCache(items: [SourcesWidgetsShowTests.item("a")], progress: [:]))
        #expect(await BookQuery.read(rows: rows)?.map(\.id) == ["a"], "a stock is read as none")
    }
}
#endif
