// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The library rows carry the library they belong to. A cold start after a
/// change of the selection that ended before the first load reads the rows
/// as the books of their own library, not of the newly selected one; rows
/// without the field are unknown and held as before.
struct RowsLibraryTests {
    private func item(_ id: String) -> LibraryItem {
        LibraryItem(
            id: id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: "T", authorName: "A", narratorName: nil,
                                              seriesName: nil, genres: nil, publishedYear: nil,
                                              description: nil),
                duration: 100,
                chapters: nil,
                tracks: nil
            ),
            addedAt: 1
        )
    }

    @Test("rows that all carry one library belong to it")
    func rowsOfOneLibrary() {
        #expect(LibraryRowDiff.owner(of: ["A", "A"]) == "A")
    }

    @Test("rows without the field, of two libraries, or none belong to no known library")
    func rowsOfNoKnownLibrary() {
        #expect(LibraryRowDiff.owner(of: ["A", nil]) == nil)
        #expect(LibraryRowDiff.owner(of: ["A", "B"]) == nil)
        #expect(LibraryRowDiff.owner(of: []) == nil)
    }

    @Test("rows written for a library read back as its rows")
    func theRowsKeepTheirLibrary() async throws {
        let store = try await LibraryRowStore(connection: try SQLiteConnection(path: ":memory:"))
        let cache = LibraryDiskCache(items: [item("a"), item("b")], progress: [:], libraryId: "A")
        try await store.apply(LibraryRowDiff.compute(previous: nil, current: cache))
        #expect(try await store.loadAllCounted().cache?.libraryId == "A")
    }

    @Test("rows of the first schema open as unknown, and the next write of the same items marks them")
    func oldRowsAreUnknownThenMarked() async throws {
        let db = try SQLiteConnection(path: ":memory:")
        try await db.execute("CREATE TABLE library_item (id TEXT PRIMARY KEY, position INTEGER NOT NULL, payload BLOB NOT NULL)")
        try await db.setSchemaVersion(1, of: LibraryRowStore.family)
        let encoded = try JSONEncoder().encode(item("a"))
        _ = try await db.run("INSERT INTO library_item (id, position, payload) VALUES (?, ?, ?)",
                       [.text("a"), .integer(0), .blob(encoded)])
        let store = try await LibraryRowStore(connection: db)
        let first = try await store.loadAllCounted().cache
        #expect(first?.libraryId == nil)
        let current = LibraryDiskCache(items: [item("a")], progress: [:], libraryId: "A")
        try await store.apply(LibraryRowDiff.compute(previous: first, current: current))
        #expect(try await store.loadAllCounted().cache?.libraryId == "A")
    }

    @Test("a known base of an unknown library and the same items is a diff that marks every row")
    func theDiffMarksUnknownRows() {
        let unknown = LibraryDiskCache(items: [item("a")], progress: [:])
        let marked = LibraryDiskCache(items: [item("a")], progress: [:], libraryId: "A")
        #expect(LibraryRowDiff.compute(previous: unknown, current: marked).stampsAll)
        #expect(LibraryRowDiff.compute(previous: marked, current: marked).isEmpty)
    }

    @Test("the cold start takes the rows' own library before the selection", .needsTheSources)
    func theStockLibraryIsTheRowsOwn() throws {
        let text = try FetchAnswerTests.squeezedSource("Sources/ViewModels/LibraryViewModel.swift")
        #expect(text.contains("stockLibrary = cache?.libraryId ?? AppStorageKeys.string(AppStorageKeys.selectedLibraryId)"))
    }
}
#endif
