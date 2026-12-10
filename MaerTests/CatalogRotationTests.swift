// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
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

    @Test("Fence: the three rotating rows rotate per query in the client, which asks the rule", .needsTheSources)
    func theRotatingRowsAskTheRule() throws {
        // The page of the day belongs to each query (one per language), so
        // the fallback to page 1 is asked where the queries are made.
        let client = try FetchAnswerTests.squeezedSource("Sources/Networking/FreeCatalogClients.swift")
        #expect(client.contains("CatalogRotation.retriesFirst("), "a rotating query stands empty behind the end of its stock")
        let loader = try FetchAnswerTests.squeezedSource("Sources/ViewModels/CatalogSourceLoader.swift")
        let rotating = loader.components(separatedBy: ".rotating(").count - 1
        #expect(rotating == 3, "rotating rows that do not rotate per query: \(3 - rotating)")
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

    @Test("Fence: the rotating rows rotate by their query, the fixed number only as the fallback", .needsTheSources)
    func theRowsRotateByTheirQuery() throws {
        // The three rows of the loader; the shelves of the client keep their
        // own fixed windows until their own step.
        let loader = try FetchAnswerTests.squeezedSource("Sources/ViewModels/CatalogSourceLoader.swift")
        let client = try FetchAnswerTests.squeezedSource("Sources/Networking/FreeCatalogClients.swift")
        // The window from the remembered number, asked directly or through
        // the page of the day (`dayPage`, which asks `total`).
        let remembered = client.contains("CatalogRotation.total(remembered:") || client.contains("CatalogRotation.dayPage(")
        #expect(loader.range(of: #"CatalogRotation\.page\(total: \d"#, options: .regularExpression) == nil && remembered,
                "a rotating row cuts its window from a fixed number")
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

    @Test("Fence: no window is cut from a fixed number, but by the page of the day", .needsTheSources)
    func noWindowIsCutFromAFixedNumber() throws {
        // Stocks held on the device count themselves; Jamendo is another
        // service with a chosen window, its own row to measure.
        let allowed: Set<String> = ["ordered.count", "JamendoClient.rotationWindow"]
        var offenders: [String] = []
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let code = FetchAnswerTests.squeezed(try SourceTree.text(file))
            let regex = try NSRegularExpression(pattern: #"CatalogRotation\.page\( ?total: ([^,]+),"#)
            for match in regex.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
                guard let range = Range(match.range(at: 1), in: code) else { continue }
                let total = String(code[range]).trimmingCharacters(in: .whitespaces)
                if !allowed.contains(total) { offenders.append("\(file.lastPathComponent): \(total)") }
            }
        }
        #expect(offenders.isEmpty, "windows cut from a fixed number: \(offenders)")
    }
}
#endif
