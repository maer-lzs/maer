// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The history of the sync keeps no feed address with its access: a show
/// without a title is named by its shown address, access in the path is
/// shown as the host only, and a history written before is read masked and
/// stored masked again.
struct SyncHistoryRedactionTests {
    static let queryFeed = "https://feeds.example/show?token=abc"
    static let pathFeed = "https://example.supercast.com/feeds/GEHEIM123"

    /// A history entry as an older build stored it, past every rule of today.
    static func oldEntry(_ lines: [String]) -> SyncHistoryEntry {
        SyncHistoryEntry(id: UUID(), deviceId: "dev-old", startedAt: Date(timeIntervalSince1970: 1_780_000_000),
                         duration: 1, service: .gpodder, direction: .down, counters: [], error: nil,
                         guardNote: nil, removedFeeds: lines)
    }

    /// The old forms: a show without a title before its masked address, a
    /// title and its address after the long dash, a bare address.
    static let oldLines = ["\(queryFeed) · https://feeds.example/show?token=••••",
                           "A Show \u{2014} \(queryFeed)",
                           queryFeed]

    @Test("a show without a title stores no address with its access")
    func anUntitledShowStoresNoAccess() {
        let line = GPodderSync.removedLine(title: "", feedURL: Self.queryFeed)
        #expect(!line.contains("abc"), "\(line)")
    }

    @Test("access in the path is shown as the host only, with a title too")
    func accessInThePathIsHidden() {
        let untitled = GPodderSync.removedLine(title: "", feedURL: Self.pathFeed)
        let titled = GPodderSync.removedLine(title: "A Show", feedURL: Self.pathFeed)
        #expect(!untitled.contains("GEHEIM123"), "\(untitled)")
        #expect(!titled.contains("GEHEIM123"), "\(titled)")
        #expect(PodcastIdentity.shownFeedAddress(Self.pathFeed) == "https://example.supercast.com/…")
    }

    @Test("an entry masks the lines of the removed feeds, whoever builds it")
    func everyEntryIsMasked() throws {
        let entry = SyncHistory.entry(service: .iCloud, direction: .down, counters: [], duration: 0,
                                      removedFeeds: Self.oldLines + ["A Show"], deviceId: "dev")
        let lines = try #require(entry.removedFeeds)
        #expect(lines.count == 4 && lines.last == "A Show")
        for line in lines { #expect(!line.contains("abc"), "\(line)") }
    }

    @Test("a history written before reads masked, in each of its old forms")
    func anOldHistoryReadsMasked() throws {
        let data = try JSONEncoder().encode(Self.oldEntry(Self.oldLines))
        let read = try JSONDecoder().decode(SyncHistoryEntry.self, from: data)
        let lines = try #require(read.removedFeeds)
        #expect(lines.count == 3)
        for line in lines { #expect(!line.contains("abc"), "\(line)") }
        #expect(lines[1].hasPrefix("A Show "), "the title of the old form went: \(lines[1])")
    }

    /// The stored row as it stands, read past the entry's own decoding.
    private nonisolated struct StoredLines: Codable, Equatable, Sendable { let removedFeeds: [String]? }

    @MainActor
    @Test("the store writes a history written before back masked")
    func theStoreWritesItBackMasked() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("synchistory-redaction-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("maer.sqlite").path
        let old = Self.oldEntry(Self.oldLines)
        let keeper = RowKeeper<SyncHistoryEntry>(database: MaerDatabase(path: path), table: .syncHistory, label: "OLD")
        keeper.write(emptying: .refused) { [old.id.uuidString: old] }
        await keeper.awaitPendingWrites()

        let store = SyncHistoryStore(database: MaerDatabase(path: path))
        await store.awaitPendingWrites()
        let reader = try #require(try MaerDatabase(path: path).readerNow())
        let rows = try KeyedRowStore<StoredLines>.loadNow(table: .syncHistory, reader: reader).rows
        let stored = try #require(rows[old.id.uuidString]?.removedFeeds)
        for line in stored { #expect(!line.contains("abc"), "the stored row still carries the access: \(line)") }
    }

    // MARK: - What must keep working

    @Test("a titled line with an address without access stays character for character")
    func aPlainLineStays() {
        let line = GPodderSync.removedLine(title: "A Show", feedURL: "https://feeds.example/open.xml")
        #expect(line == "A Show · https://feeds.example/open.xml")
        #expect(SyncHistory.redactedFeedLine(line) == line)
        #expect(SyncHistory.redactedFeedLine("Only A Title") == "Only A Title")
    }

    @Test("an entry without removed feeds reads as none")
    func noRemovedFeedsReadsAsNone() throws {
        let data = try JSONEncoder().encode(Self.oldEntry([]))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["removedFeeds"] = nil
        let read = try JSONDecoder().decode(SyncHistoryEntry.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(read.removedFeeds == nil)
    }
}
#endif
