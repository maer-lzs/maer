// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import os
import Testing
@testable import Maer

/// A row filled from the kept stock says loading while the stock loads, on
/// every surface that shows it, and every reader of the stock waits for it
/// or asks what it knows.
@MainActor
@Suite(.serialized)
struct StockLaneTests {
    @Test("a row from the stock: loading while it loads, its titles once held, empty without a stock or a source")
    func theRowFollowsTheRead() {
        let titles = { ["a", "b"] }
        let loading = StockLane.of(read: .loading, active: true, items: titles)
        #expect(loading.loading && loading.items.isEmpty, "a loading stock did not say so")
        let held = StockLane.of(read: .held(entries: 2), active: true, items: titles)
        #expect(!held.loading && held.items == ["a", "b"])
        let none = StockLane.of(read: .none, active: true, items: { [String]() })
        #expect(!none.loading && none.items.isEmpty)
        let off = StockLane.of(read: .loading, active: false, items: titles)
        #expect(!off.loading && off.items.isEmpty, "a switched-off source showed a row")
    }

    @Test("the Gutenberg row says loading while its stock loads and stops saying it once the stock is held")
    func theGutenbergRowLeavesLoading() async throws {
        let suite = "StockLaneTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let gate = DispatchSemaphore(value: 0)
        let stock = CatalogStock(surface: CatalogSource.gutenberg.rawValue, takenAt: 1, entries: [
            CatalogStockEntry(id: "g1", title: "g1", creator: nil, subjects: ["Music"], downloads: 1, licenseurl: nil, year: nil),
        ])
        let service = CatalogStockService(fetch: CatalogStockRetryTests.FailingFetch(), onWiFi: { true }, retryDefaults: defaults,
                                          decode: { _ in
                                              _ = gate.wait(timeout: .now() + 2)
                                              return CatalogStockStore.Reading(stock: stock, file: "present")
                                          },
                                          fileStands: { _ in true })
        let during = CatalogShelfEntries.gutenbergMusicFill(classical: false, stocks: service, active: true)
        #expect(during.loading, "the row did not say loading while its stock loaded")
        gate.signal()
        _ = await service.awaitStock(CatalogSource.gutenberg.rawValue)
        let after = CatalogShelfEntries.gutenbergMusicFill(classical: false, stocks: service, active: true)
        #expect(!after.loading, "the row still said loading once the stock was held")
    }

    private static func source(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent(path)))
    }

    /// Both surfaces that mix Gutenberg among other sources ask the fill and
    /// draw no placeholder of their own: the mixed row of the Music tab and
    /// the Browse page take Gutenberg in once the stock is held, so nothing
    /// below them moves when the load ends. The Gutenberg row of its own
    /// (`GutenbergMusicRow`, the Music tab in sections) says it loads.
    @Test("the mixed surfaces ask the fill without a placeholder of their own, the Gutenberg row of its own says it loads", .needsTheSources)
    func bothSurfacesShowTheLoad() throws {
        var missing: [String] = []
        let music = try Self.source("Sources/Views/Music/MusicView.swift")
        let mixed = music.range(of: "private var browseRow").flatMap { start in
            music.range(of: "private var catalogSections", range: start.upperBound..<music.endIndex).map { music[start.lowerBound..<$0.lowerBound] }
        }
        if let mixed {
            if !mixed.contains("gutenbergMusicFill(") { missing.append("MusicView.browseRow asks no fill") }
            if mixed.contains("ShelfPlaceholderRow") { missing.append("MusicView.browseRow draws its own placeholder") }
        } else {
            missing.append("MusicView.browseRow not found")
        }
        if !(try Self.source("Sources/Views/BrowseRow.swift")).contains("gutenbergMusicFill(") { missing.append("BrowseRow.swift asks no fill") }
        let own = try Self.source("Sources/Views/Music/GutenbergMusicRow.swift")
        if !own.contains("KeptRead.placeholder(") || !own.contains("ShelfPlaceholderRow") { missing.append("GutenbergMusicRow says no load") }
        #expect(missing.isEmpty, "surfaces of the Gutenberg row: \(missing)")
    }

    /// The calls that read the stock service: a reader of its stock or
    /// index, and the rows that read through it.
    static let readerCalls = ["stockService.stock(", "stockService.index(", "stockService.read(",
                              "CatalogStockService.shared.stock(", "CatalogStockService.shared.index(",
                              "gutenbergMusicFill(", "gutenbergMusicLane("]

    /// Whether the text declares an observed property that holds the stock
    /// service: by its type or by its value.
    static func observesService(in text: String) -> Bool {
        text.range(of: #"@ObservedObject\s+(private\s+)?var\s+\w+\s*(:\s*CatalogStockService\b|=\s*CatalogStockService\.shared\b)"#,
                   options: .regularExpression) != nil
    }

    @Test("every view that reads the stock service in its file observes the service", .needsTheSources)
    func everyReadingViewObserves() throws {
        var unobserved: [String] = []
        for file in SourceTree.files(under: SourceTree.root.appendingPathComponent("Sources/Views")) where file.pathExtension == "swift" {
            let text = try Self.source(SourceTree.relativePath(of: file))
            guard Self.readerCalls.contains(where: text.contains) else { continue }
            if !Self.observesService(in: text) { unobserved.append(file.lastPathComponent) }
        }
        #expect(unobserved.isEmpty, "views that read the stock without observing it: \(unobserved)")
        // The reader sees what it should see: the service held in a plain
        // let next to another observed object is no observation.
        #expect(!Self.observesService(in: "@ObservedObject var recommendations = PodcastRecommendationsStore.shared\nlet stocks = CatalogStockService.shared"),
                "a service held without observing it passed")
        #expect(Self.observesService(in: "@ObservedObject private var stockService = CatalogStockService.shared"))
        #expect(Self.observesService(in: "@ObservedObject var stockService: CatalogStockService"))
    }

    /// A read of the service's stock or index, and the function around it
    /// up to the call: it waits for the stock or asks what the service knows.
    static func unwaitedReads(in text: String, file: String) -> [String] {
        let lines = text.components(separatedBy: "\n")
        var found: [String] = []
        for (index, line) in lines.enumerated() {
            guard let receiver = ["stockService.", "stocks.", "CatalogStockService.shared."].first(where: { r in
                line.contains(r + "stock(") || line.contains(r + "index(")
            }) else { continue }
            _ = receiver
            var start = index
            while start > 0, !lines[start].contains("func "), !lines[start].contains("var body") { start -= 1 }
            let before = lines[start...index].joined(separator: "\n")
            let call = before.range(of: "stock(", options: .backwards).map { before[..<$0.lowerBound] } ?? Substring(before)
            if !call.contains("awaitStock(") && !call.contains("KeptRead.") { found.append("\(file):\(index + 1)") }
        }
        return found
    }

    @Test("every reader of the stock service waits for the stock or asks what it knows", .needsTheSources)
    func everyReaderWaitsOrAsks() throws {
        var unwaited: [String] = []
        for file in ProjectFileIntegrityTests.sourceFiles() where file.lastPathComponent != "CatalogStockService.swift" {
            let text = try SourceTree.text(file)
            unwaited += Self.unwaitedReads(in: text, file: file.lastPathComponent)
        }
        #expect(unwaited.isEmpty, "readers that read a loading stock as none: \(unwaited)")
        // The reader sees what it should see.
        #expect(Self.unwaitedReads(in: "func a() {\n    let s = stockService.stock(x)\n}", file: "a").count == 1)
        #expect(Self.unwaitedReads(in: "func a() async {\n    _ = await stockService.awaitStock(x)\n    let i = stockService.index(x)\n}", file: "b").isEmpty)
        #expect(Self.unwaitedReads(in: "var body: some View {\n    let r = KeptRead.placeholder(stockService.read(x))\n    let s = stockService.stock(x)\n}", file: "c").isEmpty)
    }
}
#endif
