// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The big answers are read, and the lists rebuilt, away from the main
/// thread. The clients assert it in a debug build where they decode, so a
/// decode moved back onto the main thread stops the run there.
struct OffMainDecodeTests {

    private static let libraryPage = """
    {"results":[{"id":"b1","addedAt":123,"media":{"metadata":{"title":"T","authorName":"A"},"duration":10}}],"total":1}
    """

    @Test("the client of Audiobookshelf reads a page of the library away from the main thread, whole")
    @MainActor
    func decodeOffMainEqualsOnMain() async throws {
        let page = Self.libraryPage
        let server = try await LoopbackServer.start { _ in .answer(.json(page)) }
        defer { server.stop() }
        let client = APIClient(baseURL: server.url(), token: "t")
        let answer = try await client.fetchLibraryItemsPage(libraryId: "l1", limit: 1, page: 0)
        #expect(answer.items.map(\.id) == ["b1"] && answer.total == 1)
        #expect(answer.items.first?.title == "T")
    }

    // MARK: - Off-main rebuild equivalence

    private func entry(_ id: String, title: String, added: Double, started: Bool = false) -> LibraryItem {
        LibraryItem(
            id: id,
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: title, authorName: nil, narratorName: nil,
                                              seriesName: nil, genres: nil, publishedYear: nil,
                                              description: nil),
                duration: 100, chapters: nil, tracks: nil
            ),
            addedAt: added
        )
    }

    /// There is no age cutoff. Continue is the row of ALL started books, a
    /// four-week-old start included. Rediscover keeps its own
    /// threshold over continueAll; the overlap is wanted.
    @Test("Continue keeps stale AND undated entries — the cutoff must not return")
    func continueAgeCutoff() async {
        let now = Date().timeIntervalSince1970
        let items = [entry("fresh", title: "Fresh", added: 10),
                     entry("stale", title: "Stale", added: 20),
                     entry("undated", title: "Undated", added: 30)]
        let progress = [
            "fresh": BookProgress(fraction: 0.3, isFinished: false,
                                  lastUpdate: now - 60),
            // A REAL date, four weeks back. Past the three-week threshold.
            "stale": BookProgress(fraction: 0.3, isFinished: false,
                                  lastUpdate: now - RediscoverSections.pausedAfter - 86_400 * 7),
            // No date recorded at all: still started, so it stays.
            "undated": BookProgress(fraction: 0.3, isFinished: false, lastUpdate: 0),
        ]
        let input = LibraryViewModel.RebuildInput(
            items: items, progress: progress, queued: [:],
            localCache: [], seedContinue: [], seedRecent: [],
            sort: .titel, ascending: true, filter: .alle, downloadedIds: []
        )
        let output = await Task.detached { LibraryViewModel.computeRebuild(input) }.value
        let ids = Set(output.continueListening.map(\.id))
        #expect(ids.contains("fresh"))
        #expect(ids.contains("undated"))
        // The C-regression guard: a stale start STAYS in Continue.
        #expect(ids.contains("stale"))

        // Rediscover's source stays the unfiltered list (superset by design.
        // Manual hides are the only difference).
        let all = Set(output.continueAll.map(\.id))
        #expect(all.isSuperset(of: ids))
    }

    @Test("computeRebuild output matches the on-main derivation rules")
    func rebuildSnapshotEquivalence() async {
        let items = [entry("b1", title: "Zeta", added: 10),
                     entry("b2", title: "Alpha", added: 30)]
        let seedItem = entry("b3", title: "SeedBook", added: 20)
        let progress = [
            "b1": BookProgress(fraction: 0.5, isFinished: false, lastUpdate: 100),
            "b3": BookProgress(fraction: 0.2, isFinished: false, lastUpdate: 200),
        ]
        let input = LibraryViewModel.RebuildInput(
            items: items, progress: progress, queued: [:],
            localCache: [], seedContinue: [seedItem], seedRecent: [seedItem],
            sort: .titel, ascending: true, filter: .alle, downloadedIds: []
        )
        let output = await Task.detached { LibraryViewModel.computeRebuild(input) }.value

        #expect(output.entries.map(\.id) == ["b1", "b2"])
        // Continue: started b1 from the pages + seeded b3, newest lastUpdate first.
        #expect(output.continueListening.map(\.id) == ["b3", "b1"])
        // Recently: union incl. seed, newest addedAt first.
        #expect(output.recentlyAdded.map(\.id) == ["b2", "b3", "b1"])
        // Pre-warmed memo lists equal the pure statics over the same entries.
        #expect(output.sorted.map(\.id) == LibraryViewModel.sortedFiltered(
            entries: output.entries, sort: .titel, ascending: true,
            filter: .alle, downloadedIds: []).map(\.id))
        #expect(output.grouped.count == LibraryViewModel.seriesGrouped(
            entries: output.entries, ascending: true, filter: .alle, downloadedIds: []).count)
    }

    @Test("Downloaded filter over the snapshot mirrors isDownloaded semantics")
    func downloadedFilterSnapshot() {
        let entries = [
            LibraryEntry(item: entry("srv1", title: "A", added: 1), progress: nil),
            LibraryEntry(item: entry("local:x", title: "B", added: 2), progress: nil),
            LibraryEntry(item: entry("srv2", title: "C", added: 3), progress: nil),
        ]
        let filtered = LibraryViewModel.sortedFiltered(
            entries: entries, sort: .titel, ascending: true,
            filter: .heruntergeladen, downloadedIds: ["srv2"])
        // Local files are offline-available by definition; srv2 is downloaded.
        #expect(Set(filtered.map(\.id)) == ["local:x", "srv2"])
    }

    @Test("the client of Subsonic reads a page of albums away from the main thread")
    @MainActor
    func subsonicEnvelopeDecodesOffMain() async throws {
        let json = """
        {"subsonic-response":{"status":"ok","version":"1.16.1","albumList2":{"album":[{"id":"al1","name":"N","artist":"Ar","created":"2026-01-01T00:00:00.000Z"}]}}}
        """
        let server = try await LoopbackServer.start { _ in .answer(.json(json)) }
        defer { server.stop() }
        let client = try #require(SubsonicClient(serverURL: server.url().absoluteString, username: "hoerer", password: "geheim-42"))
        let albums = try await client.albumList2(type: "newest")
        #expect(albums.map(\.id) == ["al1"])
    }
}
#endif
