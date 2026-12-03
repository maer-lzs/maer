// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A catalog that could not be updated for longer than its own rhythm says
/// when it was last updated, quietly, without a promise. Counted in day
/// changes on the stock's one clock: a daily catalog after more than one
/// day change, a dump after more than its 30.
struct CatalogLastUpdatedTests {
    private let day = 86_400.0
    private let now = Date(timeIntervalSince1970: 20_000 * 86_400 + 43_200)

    private func stock(daysAgo: Double, surface: String = "librivox") -> CatalogStock {
        CatalogStock(surface: surface, takenAt: now.timeIntervalSince1970 - daysAgo * day, entries: [])
    }

    @Test("the rule as a table, in day changes")
    func theTable() {
        let line = { (stock: CatalogStock, dump: Bool) in
            CatalogStockRules.lastUpdatedLine(stock, isDump: dump, isReady: true, now: now)
        }
        #expect(line(stock(daysAgo: 1), false) == nil, "daily, taken yesterday: nothing")
        let dayBefore = stock(daysAgo: 2)
        #expect(line(dayBefore, false) == Date(timeIntervalSince1970: dayBefore.takenAt), "daily, the day before yesterday: the line")
        #expect(line(stock(daysAgo: 10), true) == nil, "a dump, ten days ago: nothing")
        let old = stock(daysAgo: 31)
        #expect(line(old, true) == Date(timeIntervalSince1970: old.takenAt), "a dump, 31 days ago: the line")
        #expect(line(stock(daysAgo: 30), true) == nil, "a dump, 30 days ago: its run is due today, not a day ago")
        #expect(CatalogStockRules.lastUpdatedLine(CatalogStock(surface: "librivox", takenAt: 0, entries: []),
                                                  isDump: false, isReady: true, now: now) == nil, "never taken: nothing")
        #expect(CatalogStockRules.lastUpdatedLine(dayBefore, isDump: false, isReady: false, now: now) == nil, "not ready: nothing")
        #expect(CatalogStockRules.lastUpdatedLine(nil, isDump: false, isReady: true, now: now) == nil, "no stock: nothing")
    }

    @Test("a fresh Gutenberg stock waiting for its class is not stale: the class is no age")
    func theClassIsNoAge() {
        let entry = CatalogStockEntry(id: "g1", title: "A", creator: nil, subjects: [], downloads: nil,
                                      licenseurl: nil, year: nil, music: nil)
        let fresh = CatalogStock(surface: CatalogSource.gutenberg.rawValue, takenAt: now.timeIntervalSince1970 - day, entries: [entry])
        #expect(GutenbergMusic.needsClass(fresh), "the precondition: the class is missing")
        #expect(CatalogStockRules.lastUpdatedLine(fresh, isDump: true, isReady: true, now: now) == nil)
    }

    @Test("the notice says the line where the rule gives a date; the service reads the kept stock; the three places hand it in", .needsTheSources)
    func theNoticeAndItsPlaces() throws {
        let notice = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/CatalogStockNotice.swift"))
        #expect(notice.contains("Text(\"Last updated on \\(lastUpdated.formatted(date: .abbreviated, time: .omitted)).\")"),
                "the notice does not say the line")
        let service = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/CatalogStockService.swift"))
        let method = try #require(service.range(of: "    func lastUpdated(_ surface: String, now: Date = Date()) -> Date? {"))
        let body = service[method.upperBound...].prefix(500)
        #expect(body.contains("kept(surface)") && !body.contains("store.load"), "the line reads the stock file per appearance")
        #expect(body.contains("CatalogStockRules.lastUpdatedLine("), "the service does not ask the rule")
        var handed = 0
        for file in ["Sources/Views/CatalogSourcePage.swift", "Sources/Views/Music/ArchiveMusicPages.swift"] {
            let text = try SourceTree.text(SourceTree.root.appendingPathComponent(file))
            handed += text.components(separatedBy: "lastUpdated: stockService.lastUpdated(").count - 1
        }
        #expect(handed == 3, "the three places hand in \(handed)")
    }

    @Test("the sentence is in German as chosen, and in Spanish, French and Italian", .needsTheSources)
    func theSentenceIsTranslated() throws {
        let key = "Last updated on %@."
        let values = try CatalogValues.all().filter { $0.catalog == "Localizable" && $0.key == key && $0.part.isEmpty }
        #expect(values.first { $0.language == "de" }?.text == "Zuletzt aktualisiert am %@.")
        for language in ["es", "fr", "it"] {
            let text = values.first { $0.language == language }?.text ?? ""
            #expect(!text.isEmpty && text != key, "\(language): \(text)")
        }
    }
}
#endif
