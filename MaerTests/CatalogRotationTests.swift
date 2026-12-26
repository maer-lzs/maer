// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// The row shows today's pick from the good part of the stock. The stock
/// sizes below are the ones MEASURED at archive.org.
struct CatalogRotationTests {
    private func day(_ iso: String) -> Date {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "UTC")
        return f.date(from: iso)!
    }

    @Test("the page is stable within a day and moves with the date")
    func stableWithinTheDayMovingAcrossDays() {
        let total = 61_112   // netlabels, licensed
        let a = CatalogRotation.page(total: total, rowSize: 12, on: day("2026-08-09"))
        let sameDayLater = CatalogRotation.page(total: total, rowSize: 12,
                                                on: day("2026-08-09").addingTimeInterval(3600 * 13))
        let next = CatalogRotation.page(total: total, rowSize: 12, on: day("2026-08-10"))
        #expect(a == sameDayLater, "a row must not jump between two looks on the same day")
        #expect(a != next, "and it must be a different page tomorrow")
    }

    @Test("the window stays inside the top tenth of the stock")
    func windowIsTheTopTenth() {
        // 6.794 jazz titles, 12 per row ⇒ 56 pages ⇒ deepest item is #672,
        // i.e. still inside the top 10 %.
        var deepest = 0
        for offset in 0..<400 {
            let date = day("2026-08-09").addingTimeInterval(Double(offset) * 86_400)
            let page = CatalogRotation.page(total: 6_794, rowSize: 12, on: date)
            deepest = max(deepest, page * 12)
        }
        #expect(deepest <= 6_794 / 10 + 12)
        #expect(deepest > 12, "over a year it must have moved at all")
    }

    @Test("small surfaces do not rotate")
    func tinySurfacesStayOnPageOne() {
        // A curated surface with fewer than rowSize*10 items has no second
        // page worth showing. Rotating it would only shuffle the same items.
        #expect(CatalogRotation.page(total: 100, rowSize: 12, on: day("2026-08-09")) == 1)
        #expect(CatalogRotation.page(total: 0, rowSize: 12, on: day("2026-08-09")) == 1)
        // Gospel (600 titles) is exactly such a case: 600/10/12 = 5 pages.
        let gospel = CatalogRotation.page(total: 600, rowSize: 12, on: day("2026-08-09"))
        #expect((1...5).contains(gospel))
    }

    @Test("every day of a year yields a valid page")
    func neverOutOfRange() {
        for offset in 0..<365 {
            let date = day("2026-01-01").addingTimeInterval(Double(offset) * 86_400)
            let page = CatalogRotation.page(total: 4_271, rowSize: 12, on: date)
            #expect(page >= 1)
            #expect(page <= 4_271 / 10 / 12 + 1)
        }
    }

    private func items(_ ids: [String]) -> [LibraryItem] {
        ids.map { LibraryItem(id: $0, media: nil, addedAt: nil) }
    }

    @Test("a twin sorts to the back of the later shelf, and no shelf empties")
    func twinsMoveBackWithoutDiscard() {
        // The case as reported: one album standing on top of two genre
        // shelves at once. It belongs in both; only the same excerpt on
        // top twice is wrong.
        let stock = ["rock": items(["twin", "r1", "r2"]),
                     "indie": items(["twin", "i1", "i2"])]
        let out = CatalogRotation.twinFree(stock, order: ["rock", "indie"],
                                           previewLimit: 12)
        #expect(out["rock"]?.map(\.id) == ["twin", "r1", "r2"],
                "the first shelf in browse order keeps its excerpt")
        #expect(out["indie"]?.map(\.id) == ["i1", "i2", "twin"],
                "the later shelf moves the twin back and loses nothing")
    }

    @Test("the rule follows browse order, not arrival order")
    func browseOrderDecides() {
        let stock = ["a": items(["x"]), "b": items(["x", "y"])]
        // The same stock through two different browse orders proves the
        // dictionary (arrival) plays no part in the outcome.
        let ab = CatalogRotation.twinFree(stock, order: ["a", "b"], previewLimit: 12)
        let ba = CatalogRotation.twinFree(stock, order: ["b", "a"], previewLimit: 12)
        #expect(ab["b"]?.map(\.id) == ["y", "x"])
        #expect(ba["b"]?.map(\.id) == ["x", "y"])
    }

    @Test("only the visible preview counts as standing on top")
    func onlyThePreviewCounts() {
        // An item beyond the preview limit of the earlier shelf was never
        // on screen there, so the later shelf may show it in front.
        let stock = ["a": items(["1", "2", "3"]), "b": items(["3", "z"])]
        let out = CatalogRotation.twinFree(stock, order: ["a", "b"], previewLimit: 2)
        #expect(out["b"]?.map(\.id) == ["3", "z"])
    }

    @Test("the total survives the reorder on the counted surfaces")
    func totalsStay() {
        let stock: [String: (items: [LibraryItem], total: Int?)] =
            ["a": (items(["x"]), 400), "b": (items(["x", "y"]), nil)]
        let out = CatalogRotation.twinFree(stock, order: ["a", "b"], previewLimit: 12)
        #expect(out["a"]?.total == 400)
        #expect(out["b"]?.items.map(\.id) == ["y", "x"])
        #expect(out["b"]?.total == nil)
    }

    @Test("a page behind the first that came back empty asks the first once; a failure is no empty page")
    func anEmptyPageAsksTheFirst() {
        #expect(CatalogRotation.retriesFirst(page: 5, received: 0), "the row of the day stood empty behind the end of its stock")
        #expect(!CatalogRotation.retriesFirst(page: 1, received: 0))
        #expect(!CatalogRotation.retriesFirst(page: 5, received: 12))
        #expect(!CatalogRotation.retriesFirst(page: 5, received: nil), "a failed answer counted as an empty page")
    }

    private nonisolated static func doc(_ id: String) -> ArchivePopularDoc {
        ArchivePopularDoc(identifier: id, title: ArchiveStringList([id]), creator: nil, downloads: 1, runtime: nil,
                          licenseurl: nil, year: nil, subject: nil, collection: nil)
    }

    /// The page of the day belongs to each query (one per language), so the
    /// rows hand a rotation on instead of a page.
    @Test("the three popularity rows of the catalog page hand on a rotation with their measured stock, not a page")
    func theRotatingRowsHandOnARotation() async {
        let asked = Mutex<[String: CatalogPage]>([:])
        var clients = CatalogLoaderWitness.answering()
        clients.archive.popularLibriVoxByLanguage = { _, _, _, page, _ in asked.withLock { $0["librivox"] = page }; return [] }
        clients.archive.audiobooksOutsideLibriVox = { _, _, page, unfiltered in
            asked.withLock { $0["archive"] = page }
            return ([], unfiltered)
        }
        clients.archive.popularOldTimeRadio = { _, page in asked.withLock { $0["radio"] = page }; return [] }
        let before = Date()
        _ = await CatalogSourceLoader.load(using: clients, gates: CatalogLoaderWitness.allOn, keptStock: { _ in nil })
        let asks = asked.withLock { $0 }.compactMapValues(\.rotation)
        #expect(asks.mapValues(\.fixedTotal) == ["librivox": 21_711, "archive": 4_257, "radio": 2_309],
                "a popularity row shows the same page every day")
        #expect(asks.values.allSatisfy { $0.day >= before && $0.day <= Date() }, "the page belongs to another day")
    }

    @Test("a rotating query whose page of the day is empty asks page 1 once, and stays empty when that is empty too")
    func anEmptyDayPageAsksTheFirstPage() async throws {
        let own = OwnDefaults()
        defer { own.remove() }
        // 21,711 titles make 180 pages of twelve; on this day the row stands behind the first.
        let ask = CatalogRotation.Ask(fixedTotal: 21_711, day: day("2026-08-09"))
        let dayPage = CatalogRotation.dayPage(ask: ask, remembered: nil, rows: 12)
        try #require(dayPage > 1)
        var pages: [Int] = []
        let filled = try await ArchiveOrgClient.popularAtWithTotal(
            query: "small", rows: 12, page: .rotating(ask), memory: own.defaults) { _, _, page in
                pages.append(page)
                return (page == 1 ? [Self.doc("first")] : [], nil)
            }
        #expect(pages == [dayPage, 1])
        #expect(filled.docs.map(\.identifier) == ["first"], "the row stood empty behind the end of its stock")

        pages = []
        let empty = try await ArchiveOrgClient.popularAtWithTotal(
            query: "none", rows: 12, page: .rotating(ask), memory: own.defaults) { _, _, page in
                pages.append(page)
                return ([], nil)
            }
        #expect(pages == [dayPage, 1] && empty.docs.isEmpty)
    }

    @Test("the window of a query is cut from the number its last answer named, else from the fixed one")
    func theTotalIsTheRememberedOne() {
        #expect(CatalogRotation.total(remembered: 600, fixed: 21_711) == 600,
                "a language with a small stock rotated over pages it does not have")
        #expect(CatalogRotation.total(remembered: nil, fixed: 21_711) == 21_711)
        #expect(CatalogRotation.total(remembered: 0, fixed: 21_711) == 21_711)
    }

    @Test("only an answer that succeeded and named its number is remembered")
    func onlyAnAnswerWithANumberIsRemembered() {
        #expect(CatalogRotation.remembers(succeeded: true, total: 600), "the number an answer named was thrown away")
        #expect(!CatalogRotation.remembers(succeeded: true, total: nil))
        #expect(!CatalogRotation.remembers(succeeded: false, total: 600))
    }

    @Test("a rotating query cuts its window from the number its own last answer named, also after a restart")
    func theWindowFollowsTheNumberTheQueryNamed() async throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let ask = CatalogRotation.Ask(fixedTotal: 21_711, day: day("2026-08-09"))
        let dayPage = CatalogRotation.dayPage(ask: ask, remembered: nil, rows: 12)
        try #require(dayPage > 1)
        var pages: [Int] = []
        func asked(_ query: String, memory: UserDefaults, names total: Int?) async throws {
            _ = try await ArchiveOrgClient.popularAtWithTotal(query: query, rows: 12, page: .rotating(ask), memory: memory) { _, _, page in
                pages.append(page)
                return ([Self.doc("a")], total)
            }
        }
        try await asked("german", memory: own.defaults, names: 50)
        try await asked("german", memory: own.reopened, names: nil)
        try await asked("german", memory: own.reopened, names: nil)
        #expect(pages == [dayPage, 1, 1], "fifty titles fill no second page, and an answer without a number keeps the known one")
        try await asked("english", memory: own.defaults, names: nil)
        #expect(pages.last == dayPage, "the number of one query cut the window of another")
    }

    @Test("a failed rotating answer is thrown, no empty page and no number")
    func aFailedDayPageIsThrown() async throws {
        let own = OwnDefaults()
        defer { own.remove() }
        var pages = 0
        await #expect(throws: URLError.self) {
            _ = try await ArchiveOrgClient.popularAtWithTotal(
                query: "q", rows: 12, page: .rotating(.init(fixedTotal: 21_711, day: day("2026-08-09"))), memory: own.defaults) { _, _, _ in
                    pages += 1
                    throw URLError(.timedOut)
                }
        }
        #expect(pages == 1, "a failure was asked again as an empty page")
    }

    @Test("the page of the day takes the salt of its shelf and the number its query last named")
    func theDayPageTakesSaltAndTheRememberedNumber() {
        let day = Date(timeIntervalSince1970: 3 * 86_400)
        let first = CatalogRotation.dayPage(ask: .init(fixedTotal: 120_000, day: day, salt: 1), remembered: nil, rows: 12)
        let second = CatalogRotation.dayPage(ask: .init(fixedTotal: 120_000, day: day, salt: 2), remembered: nil, rows: 12)
        #expect(first != second, "two shelves began at the same place of the same window")
        // 600 fixed gives five pages (page 4 on day 3); 50 remembered gives one.
        #expect(CatalogRotation.dayPage(ask: .init(fixedTotal: 600, day: day), remembered: 50, rows: 12) == 1,
                "a shelf of 50 titles rotated over the pages of 600")
    }
}
#endif
