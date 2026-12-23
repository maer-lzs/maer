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
    @Test("no stock yet is no reading; an empty stock is an empty library")
    func noStockIsNoReading() {
        #expect(BookQuery.readItems(nil) == nil, "no stock read as an empty library")
        #expect(BookQuery.readItems([])?.isEmpty == true, "an empty stock is no empty library")
    }

    @Test("rows without a stock give no reading, rows with a stock give theirs")
    func theRowsWithoutAStockGiveNoReading() async throws {
        let rows = try await LibraryRowStore(connection: try SQLiteConnection(path: ":memory:"))
        #expect(await BookQuery.read(rows: rows) == nil, "the rows' reading makes an empty library of no stock")
        _ = try await rows.replaceAll(LibraryDiskCache(items: [SourcesWidgetsShowTests.item("a")], progress: [:]))
        #expect(await BookQuery.read(rows: rows)?.map(\.id) == ["a"], "a stock is read as none")
    }
}
#endif
