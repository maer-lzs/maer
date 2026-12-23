// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Continue holds titles of every source: the warm-up asks each title's own
/// source for its cover, never the library's server for all of them.
@MainActor
struct CoverOwnerPrefetchTests {
    /// The library's own server, which notes the covers it is asked for.
    private final class NotingProvider: AudioProvider {
        var asked: [String] = []
        var providerId: String { "noting" }
        var keepsMarksOnDevice: Bool { false }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw APIError.http(404, "") }
        func coverURL(forItemId itemId: String) -> URL? {
            asked.append(itemId)
            return nil
        }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// A Musopen recording's cover is drawn on the device, so the warm-up
    /// brings it into the cache without a network.
    @Test("the warm-up asks the source that owns the id for the cover")
    func theOwnerGivesTheCover() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let cache = ImageCache(root: own.url)
        let recording = MusopenCatalog.Recording(
            pageId: Int.random(in: 900_000_000...999_999_999), title: "File:Warm-up \(UUID().uuidString).ogg",
            artistHTML: "Giuseppe Verdi", duration: 200, licence: .publicDomain,
            audioURL: URL(string: "https://upload.wikimedia.org/a.ogg")!, pageURL: nil)
        let item = try #require(FreeCatalogProvider.shared.remember(recording: recording))
        let cover = try #require(FreeCatalogProvider.shared.coverURL(forItemId: item.id))
        let server = NotingProvider()
        let library = LibraryViewModel(provider: server, database: own.database())
        library._seedForUITest([LibraryEntry(item: item, progress: nil)])
        server.asked = []
        await Artwork.$testTiers.withValue(cache) { await library.prefetchAllCovers() }
        await cache.testDiskSettled(cover)
        #expect(cache.testCacheBytes(cover) != nil, "the title's own source was not asked for its cover")
        #expect(server.asked.isEmpty, "the library's own server was asked for \(server.asked)")
    }
}
#endif
