// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The library skips a write whose state it already wrote. Only a write
/// that landed counts as written: one that found the rows closed is tried
/// again for the same state.
@MainActor
struct LibraryRowsRetryTests {
    @Test("a state whose write found the rows closed is written at the next save; only a landed write counts as written")
    func theSignatureFollowsTheWrite() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        // The folder of the database is missing, so the rows do not open.
        let folder = own.file("later")
        let database = MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path)
        let model = LibraryViewModel(provider: MockProvider(), database: database)
        model.entries = [LibraryEntry(item: Self.item("b1"), progress: nil)]
        model._testPersistCache()
        await model._testAwaitCacheWrite()
        try #require(!database.isOpen, "the precondition: the rows did not open")
        #expect(model.lastSavedSignature == nil, "a write that found the rows closed counts as written")

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        model._testPersistCache()
        await model._testAwaitCacheWrite()
        let rows = try await LibraryRowStore(connection: try database.connection())
        #expect(try await rows.loadAllCounted().cache?.items.map(\.id) == ["b1"], "the same state was not written again")
        #expect(model.lastSavedSignature != nil, "a landed write is not remembered")
    }

    private static func item(_ id: String) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(
            metadata: LibraryItemMetadata(title: id, authorName: nil, narratorName: nil, seriesName: nil,
                                          genres: nil, publishedYear: nil, description: nil),
            duration: 100, chapters: nil, tracks: nil), addedAt: 1)
    }
}
#endif
