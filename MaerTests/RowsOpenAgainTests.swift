// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The library opens its rows once and shares the opening. One that gave
/// nothing (the database could not be opened) is tried again at the next
/// question, not kept for the rest of the process.
@MainActor
struct RowsOpenAgainTests {
    @Test("rows that could not be opened at the first question are opened at the next one and shown")
    func aFailedOpeningIsAskedAgain() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        // The folder of the database is missing, so the rows do not open.
        let folder = own.file("later")
        let database = MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path)
        let model = LibraryViewModel(provider: MockProvider(), database: database)
        await model.showCachedLibraryIfAvailable()
        try #require(!database.isOpen, "the precondition: the rows did not open")
        #expect(!model.entries.contains { $0.id == "b1" })

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let rows = try await LibraryRowStore(connection: try database.connection())
        let book = LibraryItem(id: "b1", media: LibraryItemMedia(
            metadata: LibraryItemMetadata(title: "One", authorName: nil, narratorName: nil, seriesName: nil,
                                          genres: nil, publishedYear: nil, description: nil),
            duration: 100, chapters: nil, tracks: nil), addedAt: 1)
        _ = try await rows.replaceAll(LibraryDiskCache(items: [book], progress: [:]))
        await model.showCachedLibraryIfAvailable()
        #expect(model.entries.contains { $0.id == "b1" }, "the failed opening was kept: the rows are not read")
    }
}
#endif
