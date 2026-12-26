// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Rows that were emptied, rows never written and rows that do not read are
/// three answers. Only the first takes the books out of the device's search.
struct LibraryRowsEmptiedTests {
    private static let progress = ["li_a": BookProgress(fraction: 0.5, isFinished: false, lastUpdate: 1)]

    /// The rows of a library with one book, on a database of their own.
    private func filled(progress: [String: BookProgress] = [:]) async throws -> (rows: LibraryRowStore, db: SQLiteConnection) {
        let db = try SQLiteConnection(path: ":memory:")
        let rows = try await LibraryRowStore(connection: db)
        _ = try await rows.replaceAll(LibraryDiskCache(items: [CatalogDatabaseTests.item("li_a", title: "Alpha")], progress: progress))
        return (rows, db)
    }

    @Test("a library emptied by a write takes its books out of the search")
    @available(iOS 27, *)
    @MainActor
    func anEmptiedLibraryLeavesTheSearch() async throws {
        let rows = try await filled().rows
        let owners = OutwardSamples.owners(["li_a": OutwardSamples.serverA])
        let stock = BookStock(rows: { rows }, tags: { OutwardServerTag.tagOf(owners: owners, salt: OutwardSamples.saltA) })
        let books = SpotlightRecorder()
        await SpotlightIndex.$ownStand.withValue(SpotlightIndex.Stand(books: books.index(),
                                                                      shows: SpotlightRecorder().index(naming: \.id))) {
            await BookStock.$own.withValue(stock) { await SpotlightIndex.reconcile(signedIn: { true }) }
        }
        #expect(books.calls == ["remove", "add li_a"], "the precondition: the book is in the search: \(books.calls)")

        _ = try await rows.replaceAll(LibraryDiskCache(items: [], progress: [:]))
        books.calls = []
        // A stand of its own: the next start knows nothing of the last pass.
        await SpotlightIndex.$ownStand.withValue(SpotlightIndex.Stand(books: books.index(),
                                                                      shows: SpotlightRecorder().index(naming: \.id))) {
            await BookStock.$own.withValue(stock) { await SpotlightIndex.reconcile(signedIn: { true }) }
        }
        #expect(books.calls == ["remove"], "the book of the emptied library stays in the search: \(books.calls)")
    }

    @Test("an emptied library is known as empty after the rows are opened again")
    func emptiedOutlivesTheOpening() async throws {
        let (rows, db) = try await filled()
        _ = try await rows.replaceAll(LibraryDiskCache(items: [], progress: [:]))
        let again = try await LibraryRowStore(connection: db)
        #expect(await BookQuery.read(rows: again)?.isEmpty == true, "emptied rows read as never written")
        #expect(try await again.loadAll() == nil, "the start and the view without a network take empty rows for a stock")
    }

    /// The tables as the build before made them, emptied by it: nothing in
    /// them tells that from rows never written.
    @Test("empty rows of an earlier build stay unknown, and so do rows never written")
    func anEarlierBuildsEmptyRowsStayUnknown() async throws {
        let db = try SQLiteConnection(path: ":memory:")
        try await db.execute("""
            CREATE TABLE library_item (id TEXT PRIMARY KEY, position INTEGER NOT NULL, payload BLOB NOT NULL, library_id TEXT)
            """)
        try await db.execute("CREATE TABLE book_progress (item_id TEXT PRIMARY KEY, payload BLOB NOT NULL)")
        try await db.setSchemaVersion(2, of: LibraryRowStore.family)
        #expect(await BookQuery.read(rows: try await LibraryRowStore(connection: db)) == nil, "an earlier build's empty rows read as emptied")
        let fresh = try await LibraryRowStore(connection: try SQLiteConnection(path: ":memory:"))
        #expect(await BookQuery.read(rows: fresh) == nil, "rows never written read as emptied")
    }

    @Test("items that do not decode are no empty library, with and without progress beside them", arguments: [false, true])
    func unreadableItemsAreNoEmptyLibrary(withProgress: Bool) async throws {
        let (rows, db) = try await filled(progress: withProgress ? Self.progress : [:])
        try await db.run("UPDATE library_item SET payload = ?", [.blob(Data("nonsense".utf8))])
        #expect(await BookQuery.read(rows: rows) == nil, "items nobody could read are taken for none")
    }
}
#endif
