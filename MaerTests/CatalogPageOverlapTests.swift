// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A catalogue source page counts the titles it shows in more than one row
/// and says so in one line per pass: that is how the question "does the
/// page show a title twice" is measured on the page itself.
struct CatalogPageOverlapTests {
    @Test("a title in two rows counts once as a duplicate, one twice in the same row does not")
    func aTitleInTwoRowsCounts() {
        let count = CatalogPageOverlap.count(rows: [["a", "b", "c"], ["c", "d"], [], ["b", "c", "e", "e"]])
        #expect(count.rows == 3, "an empty row counted")
        #expect(count.titles == 5)
        #expect(count.duplicates == 2, "the titles in two rows or more are b and c")
        #expect(count.examples == ["b", "c"])
        #expect(CatalogPageOverlap.count(rows: [["x", "x"], ["y"]]).duplicates == 0,
                "a title twice in one row counted as standing in two rows")
        #expect(CatalogPageOverlap.count(rows: [["a", "b", "c", "d"], ["a", "b", "c", "d"]]).examples == ["a", "b", "c"],
                "the line carries at most three examples")
    }

    @Test("a feed page stays silent, a page with shelves speaks only once they have answered")
    func onlyRowsThePageShowsSpeak() {
        #expect(!CatalogPageOverlap.speaks(feedBased: true, hasShelves: false, shelvesLoaded: false),
                "a feed page draws a list, its items are no row")
        #expect(!CatalogPageOverlap.speaks(feedBased: true, hasShelves: false, shelvesLoaded: true))
        #expect(!CatalogPageOverlap.speaks(feedBased: false, hasShelves: true, shelvesLoaded: false),
                "a pass cut short before the shelves answered")
        #expect(CatalogPageOverlap.speaks(feedBased: false, hasShelves: true, shelvesLoaded: true))
        #expect(CatalogPageOverlap.speaks(feedBased: false, hasShelves: false, shelvesLoaded: false),
                "a catalogue page without shelves speaks after its rows")
    }

    private static func items(_ ids: [String]) -> [LibraryItem] {
        ids.map { LibraryItem(id: $0, media: nil, addedAt: nil) }
    }

    /// A source page that holds these stocks, over a store of its own whose
    /// row of new readings holds `new`.
    @MainActor private static func page(_ source: CatalogSource, popular: [String], new: [String] = [],
                                        shelves: [String: [String]] = [:], decades: [String: [String]] = [:],
                                        answered: Bool = true) async -> CatalogSourcePage {
        var sources = CatalogSourceLoader.SourceRows()
        sources.librivoxNew = items(new)
        let loaded = sources
        let store = FreeCatalogStore(online: { true }, loadRows: { FreeCatalogLoader.Rows() },
                                     loadSources: { publish in
                                         publish?({ $0 = loaded })
                                         return loaded
                                     })
        await store.ensureSourcesLoaded()
        await eventually("the store shows its rows") { store.storedSourceRows.librivoxNew.map(\.id) == new }
        var paging = CatalogPaging()
        paging.items = items(popular)
        return CatalogSourcePage(source: source, playerCoordinator: CoordinatorRig.make(provider: MockProvider()), store: store,
                                 paging: paging, shelfStock: shelves.mapValues { (items: items($0), total: nil) },
                                 shelvesLoaded: answered, decadeStock: decades.mapValues { (items: items($0), total: nil) })
    }

    /// The names of the passes that end with the line hold
    /// `CatalogRuleFenceTests/everyPassOfTheShelvesEndsWithItsLine`.
    @Test("the line counts the rows the page draws; a feed page and a pass without an answer write none", .ownStores)
    @MainActor func thePageSaysItAfterEachPass() async throws {
        let caller = "witness-\(UUID().uuidString)"
        let began = Date()
        let shelf = try #require(CatalogGenreAxis.librivoxShelves.first?.key)
        await Self.page(.librivox, popular: ["lv:a"], shelves: [shelf: ["lv:b"]], answered: false).logOverlap(by: caller)
        await Self.page(.oerr, popular: ["lv:a"]).logOverlap(by: caller)
        let page = await Self.page(.librivox, popular: ["lv:a", "lv:b", "lv:c"], new: ["lv:b", "lv:d"], shelves: [shelf: ["lv:c", "lv:d"]])
        page.logOverlap(by: caller)
        let rows = page.overviewRows.rows.map { $0.map(\.id) }
        var lines: [String] = []
        await eventually("the line of the pass") {
            do {
                lines = try AppLogLines.library(since: began, prefix: "CATALOG page source=").filter { $0.contains("by=\(caller) ") }
            } catch {
                Issue.record("the log cannot be read: \(error)")
                return true
            }
            return !lines.isEmpty
        }
        #expect(lines.count == 1, "a page without rows to count wrote a line")
        #expect(rows.filter { !$0.isEmpty }.count == 3 && Set(rows.joined()).count == 4, "the precondition: three rows with four titles")
        #expect(lines.first?.hasPrefix("CATALOG page source=librivox by=\(caller) rows=3 titles=4 duplicates=0 ") == true)
    }

    private struct Title: Identifiable { let id: String }

    private static func ids(_ rows: [[Title]]) -> [[String]] { rows.map { $0.map(\.id) } }

    private static func titles(_ ids: [String]) -> [Title] { ids.map(Title.init) }

    @Test("shared titles go to the shorter row: two shelves with the same six titles end up equally long")
    func sharedTitlesSpreadEvenly() {
        let six = (1...6).map { "x\($0)" }
        let kept = Self.ids(CatalogPageOverlap.balanced([Self.titles(six), Self.titles(six)], buffer: nil, limit: 12))
        #expect(kept == [["x1", "x3", "x5"], ["x2", "x4", "x6"]], "three and three, not six and none: \(kept)")
        let withOwn = [Self.titles(["a", "b", "s"]), Self.titles(["s", "t"]), Self.titles(["t", "u", "v", "w"])]
        #expect(Self.ids(CatalogPageOverlap.balanced(withOwn, buffer: nil, limit: 12)) == [["a", "b"], ["s", "t"], ["u", "v", "w"]],
                "own titles stay; the middle row holds none of its own, so it is the shortest and gets both shared ones")
    }

    @Test("Popular is the buffer: if it shares titles with a shelf, the title stays in the shelf, and Popular refills from its stock")
    func popularRefillsFromItsStock() {
        let popular = Self.titles((1...30).map { "p\($0)" })
        let shelf = Self.titles((1...5).map { "p\($0)" } + (1...7).map { "s\($0)" })
        let kept = CatalogPageOverlap.balanced([popular, shelf], buffer: 0, limit: 12)
        #expect(Self.ids(kept)[1] == shelf.map(\.id), "the shelf keeps all twelve")
        #expect(Self.ids(kept)[0] == (6...17).map { "p\($0)" }, "popular shows twelve from deeper in its thirty")
        #expect(CatalogPageOverlap.refilled(popular, to: kept[0], limit: 12) == 5)
        #expect(CatalogPageOverlap.shorter([popular, shelf], to: kept, limit: 12) == 0)
    }

    @Test("every title once, no row above 12, equal stocks give the same page, a row drops out only elsewhere entirely")
    func theInvariantsHold() {
        let pool = (0..<40).map { "t\($0)" }
        let stocks = (0..<7).map { row in Self.titles((0..<20).map { pool[($0 * (row + 1) + row * 3) % pool.count] }) }
        let kept = CatalogPageOverlap.balanced(stocks, buffer: 0, limit: 12)
        let rows = Self.ids(kept)
        let count = CatalogPageOverlap.count(rows: rows)
        #expect(count.duplicates == 0, "a title stands twice: \(count.examples)")
        let longest = rows.map(\.count).max() ?? 0
        #expect(longest <= 12, "a row longer than twelve: \(rows.map(\.count))")
        for _ in 0..<20 {
            #expect(Self.ids(CatalogPageOverlap.balanced(stocks, buffer: 0, limit: 12)) == rows, "the same stocks drew another page")
        }
        let shownAll = Set(rows.joined())
        for (index, row) in rows.enumerated() where row.isEmpty {
            let lost = stocks[index].map(\.id).filter { !shownAll.contains($0) }
            #expect(lost.isEmpty, "row \(index) went empty though \(lost) stand nowhere")
        }
        let none = [Self.titles(["a", "b"]), Self.titles(["a", "b"]), Self.titles(["c"])]
        #expect(CatalogPageOverlap.emptied(none, to: CatalogPageOverlap.balanced(none, buffer: nil, limit: 12)) == 0,
                "two rows with the same titles share them")
        let whole = [Self.titles(["a", "b"]), Self.titles(["a", "b"])]
        #expect(CatalogPageOverlap.emptied(whole, to: CatalogPageOverlap.balanced(whole, buffer: 0, limit: 12)) == 1,
                "the buffer whose whole stock stands in the shelf goes")
        let noStock: [[Title]] = [[], Self.titles(["x"])]
        #expect(CatalogPageOverlap.emptied(noStock, to: CatalogPageOverlap.balanced(noStock, buffer: 0, limit: 12)) == 0,
                "a row without a stock of its own is no emptied row")
    }

    @Test("the source page draws the distribution, every row its share: Popular, the new readings, the shelves, the decades", .ownStores)
    @MainActor func thePageDrawsTheSplit() async throws {
        /// The titles of every strip the page draws, from top to bottom.
        func strips(_ page: CatalogSourcePage) -> [[String]] {
            ViewParts.drawn(in: page.catalogGrid) { value in
                ((value as? any ForEachCells)?.cellData as? [LibraryItem]).flatMap { $0.isEmpty ? nil : $0.map(\.id) }
            }
        }
        func split(_ stocks: [[String]]) -> [[String]] {
            CatalogPageOverlap.balanced(stocks.map(Self.items), buffer: 0, limit: RowPreview.limit).map { $0.map(\.id) }
        }
        let keys = CatalogGenreAxis.librivoxShelves.prefix(2).map(\.key)
        try #require(keys.count == 2)
        let popular = (1...30).map { "lv:p\($0)" }
        let new = ["lv:p1", "lv:n1", "lv:n2"]
        let first = ["lv:p2", "lv:n1"] + (1...20).map { "lv:s\($0)" }
        let second = ["lv:p3", "lv:s1", "lv:t1"]
        let librivox = strips(await Self.page(.librivox, popular: popular, new: new, shelves: [keys[0]: first, keys[1]: second]))
        #expect(librivox == split([popular, new, first, second]))
        #expect(librivox.map(\.count).max() == RowPreview.limit, "a row shows more than the limit")
        #expect(Set(librivox.joined()).count == librivox.joined().count, "a title stands twice on the page")

        let decade = try #require(CatalogGenreAxis.decadeShelves.first?.key)
        let radio = strips(await Self.page(.oldTimeRadio, popular: popular, new: new, shelves: [keys[0]: first], decades: [decade: second]))
        #expect(radio == split([popular, first, second]), "old time radio has no new readings, and its decades follow the shelves")
    }
}
#endif
