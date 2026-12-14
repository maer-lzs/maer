// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The rest of the review: work done twice, a rule written twice, a range
/// that can stop the app, an age said wrongly, an order left to chance.
struct RestOnceTests {
    private static func text(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent(path)))
    }

    private static func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    // MARK: the union of a list

    @Test("the union of two versions of a list keeps the newer side's order, the older side's own entries after it")
    func theUnionKeepsItsOrder() {
        var newer = MaerPlaylistMerge.Entry(name: "l", updatedAt: 200, itemIds: ["a", "b", "c"])
        newer.added = ["a": 1, "b": 1, "c": 1]
        var older = MaerPlaylistMerge.Entry(name: "l", updatedAt: 100, itemIds: ["c", "d", "a", "e"])
        older.added = ["c": 1, "d": 1, "a": 1, "e": 1]
        #expect(MaerPlaylistMerge.unite(older, newer, list: "l").itemIds == ["a", "b", "c", "d", "e"])
    }

    @Test("Fence: the union asks a set whether an entry is in, not the list it builds", .needsTheSources)
    func theUnionAsksASet() throws {
        let merge = try Self.text("Sources/Models/MaerPlaylistMerge.swift")
        #expect(!merge.contains("!ids.contains(item)") && merge.contains("seen.insert(item).inserted"),
                "every entry walks the whole list again")
    }

    // MARK: the days of the statistics

    @Test("the last days of the statistics: oldest first, none for zero or a negative count")
    func theDaysHaveABound() {
        #expect(ListeningStatsStore.dayOffsets(lastDays: 3) == [2, 1, 0]
                && ListeningStatsStore.dayOffsets(lastDays: 0).isEmpty
                && ListeningStatsStore.dayOffsets(lastDays: -2).isEmpty)
    }

    // MARK: the patterns of a part number

    @Test("Fence: the patterns of a part number are built once, and a broken one says so", .needsTheSources)
    func thePatternsOnce() throws {
        let order = try Self.text("Sources/Models/PodcastWorkOrder.swift")
        #expect(!order.contains("try? NSRegularExpression(") && order.contains("static let numberPatterns"),
                "four patterns are built again for every title, and a broken one is silent")
    }

    // MARK: the age of a logo

    @Test("the age of a logo: minutes below an hour, hours below a day, then days")
    func theAgeInWords() {
        // Minutes and hours in the one form of a duration, which only its
        // rule writes.
        #expect(RadioLogoReport.ageText(seconds: 300) == "gerade eben"
                && RadioLogoReport.ageText(seconds: 1_200) == "vor " + DurationText.length(minutes: 20)
                && RadioLogoReport.ageText(seconds: 7_200) == "vor " + DurationText.length(minutes: 120)
                && RadioLogoReport.ageText(seconds: 172_800) == "vor 2 Tagen")
    }

    // MARK: the order of undated entries

    @Test("undated entries of the same source position stand in a fixed order of their kinds")
    func theKindsHaveAnOrder() {
        let kinds: [RecentlyPlayedRow.Entry] = [.album(id: "a"), .station(id: "s"), .catalogTrack(id: "c"), .ownList(id: "o")]
        #expect(kinds.map(\.kindRank) == [0, 1, 2, 3])
    }

    // MARK: the grid of books

    @Test("Fence: the grid of books counts its columns and its cell width in one place", .needsTheSources)
    func theGridOnce() throws {
        let grid = try Self.text("Sources/Views/BookGridComponents.swift")
        #expect(Self.count("(minColumnWidth + gridSpacing)", in: grid) == 1, "two grids repeat the same sum")
    }

    // MARK: attributes and doc comments

    @Test("Fence: no attribute stands above the doc comment of what it marks", .needsTheSources)
    func theAttributeBelowTheComment() throws {
        var hits: [String] = []
        for file in SourceTree.files(under: SourceTree.root.appendingPathComponent("Sources")) where file.pathExtension == "swift" {
            let lines = try SourceTree.text(file).components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            for (index, line) in lines.enumerated().dropLast()
            where line.range(of: #"^@[A-Za-z]+(\(.*\))?$"#, options: .regularExpression) != nil
                && lines[index + 1].hasPrefix("///") {
                hits.append("\(SourceTree.relativePath(of: file)):\(index + 1)")
            }
        }
        #expect(hits.isEmpty, "the doc comment no longer reaches the declaration: \(hits)")
    }

    // MARK: the shortcuts

    @Test("Fence: the audiobook query is the book query", .needsTheSources)
    func theAudiobookQueryIsTheBookQuery() throws {
        let shortcuts = try Self.text("Sources/AppShortcuts.swift")
        let audiobook = shortcuts.components(separatedBy: "struct AudiobookQuery").dropFirst().first?
            .components(separatedBy: "struct BookQuery").first ?? ""
        #expect(!audiobook.isEmpty && !audiobook.contains("BookQuery.current()"), "the audiobook query repeats the book query")
    }

    @Test("Fence: the shortcuts pick entities for their ids in one place", .needsTheSources)
    func theEntitiesOnce() throws {
        let shortcuts = try Self.text("Sources/AppShortcuts.swift")
        // The pick by the same id; the books and the episodes find theirs
        // through their outward ids, a rule of their own.
        #expect(!shortcuts.contains(".first { $0.id == id }") && shortcuts.contains("EntityPick.picked("),
                "every query picks its entities itself")
    }

    @Test("Fence: the shortcuts suggest the first entries in one place", .needsTheSources)
    func theSuggestionsOnce() throws {
        let shortcuts = try Self.text("Sources/AppShortcuts.swift")
        // The cut itself; the answer to an ask is bounded by the same number
        // and passes it on.
        #expect(Self.count("prefix(BookQuery.suggestionLimit)", in: shortcuts)
                + Self.count("prefix(suggestionLimit)", in: shortcuts) == 1,
                "every query cuts its suggestions itself")
    }

    @Test("Fence: the shortcuts order episodes newest first in one place", .needsTheSources)
    func theNewestFirstOnce() throws {
        let shortcuts = try Self.text("Sources/AppShortcuts.swift")
        #expect(Self.count("sorted { $0.pubDate > $1.pubDate }", in: shortcuts) == 1, "two orders of the newest episode")
    }

    @Test("Fence: an intent brings the app to the front in one place", .needsTheSources)
    func theFrontOnce() throws {
        let both = try Self.text("Sources/AppShortcuts.swift") + Self.text("Sources/Models/WidgetShared.swift")
        #expect(Self.count("continueInForeground(nil, alwaysConfirm: false)", in: both) == 1,
                "every command brings the app to the front itself")
    }

    // MARK: the routing of the session

    @Test("Fence: the session routes an id by the one rule of its namespace", .needsTheSources)
    func theSessionAsksTheNamespace() throws {
        let session = try Self.text("Sources/AppSession.swift")
        #expect(!session.contains("hasPrefix(\"") && session.contains("ItemNamespace.source(of:"),
                "the session spells the namespaces again")
    }

    // MARK: the conflict page

    @Test("a gpodder conflict names a feed by the first subscribed show of that feed")
    func theFirstShowNamesTheFeed() {
        let one = PodcastShow(id: "a", title: "One", author: nil, artworkURL: nil, description: nil,
                              feedURL: "https://example.org/feed", episodes: [])
        let two = PodcastShow(id: "b", title: "Two", author: nil, artworkURL: nil, description: nil,
                              feedURL: "https://example.org/feed", episodes: [])
        let feed = PodcastIdentity.normalizeFeedURL("https://example.org/feed")
        #expect(GPodderConflictResolutionView.titlesByFeed([one, two])[feed] == "One")
    }

    @Test("Fence: the conflict page takes its conflicting feeds once per drawing", .needsTheSources)
    func theConflictsOnce() throws {
        let page = try Self.text("Sources/Views/GPodderConflictResolutionView.swift")
        #expect(!page.contains("private var localOnly") && !page.contains("private var serverOnly"),
                "each read of either side compares the feeds again")
    }
}
#endif
