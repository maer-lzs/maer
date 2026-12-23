// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A kept stock loads off the main thread. Whoever reads it meanwhile
    /// must not take a loading one for none.
    @Suite struct CatalogStockReadFenceTests {
        /// The calls that read the stock service: a reader of its stock or
        /// index, and the rows that read through it.
        static let readerCalls = ["stockService.stock(", "stockService.index(", "stockService.read(",
                                  "CatalogStockService.shared.stock(", "CatalogStockService.shared.index(",
                                  "gutenbergMusicFill(", "gutenbergMusicLane("]

        /// Whether the text declares an observed property that holds the
        /// stock service: by its type or by its value.
        static func observesService(in text: String) -> Bool {
            text.contains(#/@ObservedObject\s+(private\s+)?var\s+\w+\s*(:\s*CatalogStockService\b|=\s*CatalogStockService\.shared\b)/#.wordBoundaryKind(.simple))
        }

        @Test("every view that reads the stock service in its file observes the service")
        func everyReadingViewObserves() throws {
            let views = try Tree.shared.files(in: ["Sources/Views"])
            #expect(views.contains { file in Self.readerCalls.contains(where: file.code.contains) }, "no view reads the stock by these calls")
            // A service held in a plain let next to another observed object is no observation.
            let offender = TreeFile(path: "Sources/Views/X.swift", text: """
            @ObservedObject var recommendations = PodcastRecommendationsStore.shared
            let stocks = CatalogStockService.shared
            var body: some View { gutenbergMusicFill(classical: false, stocks: stocks) }
            """)
            Fence.eachFile(views, offenders: [offender]) { file in
                Self.readerCalls.contains(where: file.code.contains) && !Self.observesService(in: file.code)
                    ? ["reads the stock without observing it"] : []
            }
            #expect(Self.observesService(in: "@ObservedObject private var stockService = CatalogStockService.shared"))
            #expect(Self.observesService(in: "@ObservedObject var stockService: CatalogStockService"))
        }

        /// The reads of the stock or the index in a text whose function does
        /// not wait for the stock nor ask what the service knows before.
        static func unwaitedReads(in text: String) -> [String] {
            let lines = text.components(separatedBy: "\n")
            var found: [String] = []
            for (index, line) in lines.enumerated() {
                let reads = ["stockService.", "stocks.", "CatalogStockService.shared."].contains {
                    line.contains($0 + "stock(") || line.contains($0 + "index(")
                }
                guard reads, !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { continue }
                var start = index
                while start > 0, !lines[start].contains("func "), !lines[start].contains("var body") { start -= 1 }
                let before = lines[start...index].joined(separator: "\n")
                let call = before.range(of: "stock(", options: .backwards).map { before[..<$0.lowerBound] } ?? Substring(before)
                if !call.contains("awaitStock("), !call.contains("KeptRead.") { found.append("line \(index + 1) reads a loading stock as none") }
            }
            return found
        }

        @Test("every reader of the stock service waits for the stock or asks what it knows")
        func everyReaderWaitsOrAsks() throws {
            let readers = try Tree.shared.sources().filter { $0.name != "CatalogStockService.swift" }
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "func a() {\n    let s = stockService.stock(x)\n}")
            Fence.eachFile(readers, offenders: [offender]) { Self.unwaitedReads(in: $0.text) }
            #expect(Self.unwaitedReads(in: "func a() async {\n    _ = await stockService.awaitStock(x)\n    let i = stockService.index(x)\n}").isEmpty)
            #expect(Self.unwaitedReads(in: "var body: some View {\n    let r = KeptRead.placeholder(stockService.read(x))\n    let s = stockService.stock(x)\n}").isEmpty)
        }

        /// The record of a gap (`CatalogStockRetry.load(surface:`) is another file.
        @Test("no stock file is read past the service")
        func oneLoadPath() throws {
            let files = try Tree.shared.sources().filter { $0.name != "CatalogStockStore.swift" }
            let offenders = ["let s = store.load(surface: x)", "CatalogStockStore.shared.load(surface: x)"]
                .map { TreeFile(path: "Sources/X.swift", text: $0) }
            Fence.eachFile(files, offenders: offenders) { file in
                ["store.load(surface:", "CatalogStockStore.shared.load("].filter(file.code.contains).map { "reads a stock file with \($0)" }
            }
        }
    }

    /// Small rules of the catalogue that have one place.
    @Suite struct CatalogPlaceFenceTests {
        /// The name a stream address gives is its query; a title has a name.
        @Test("the name from an address is asked only where the title of a row is decided")
        func theAddressNameHasOnePlace() throws {
            let files = try Tree.shared.sources().filter { $0.path != "Sources/Models/FreeCatalog.swift" }
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "Text(FreeCatalog.trackDisplayTitle(contentUrl: track.contentUrl))")
            Fence.eachFile(files, offenders: [offender]) { file in
                file.code.contains("trackDisplayTitle(") ? ["asks the name of an address"] : []
            }
            #expect(try Tree.shared.file("Sources/Models/FreeCatalog.swift").code.contains("func trackDisplayTitle("))
        }

        /// A rule nobody calls describes a cover nobody draws. Read by name,
        /// so a call of another function of the same name counts too.
        @Test("every rule of the drawn cover has a caller")
        func everyCoverRuleHasACaller() throws {
            let rules = "Sources/Models/MusopenCoverArt.swift"
            let files = try Tree.shared.sources()
            let offender = try files.at(rules).appending("\nextension MusopenCoverArt { static func nobodyAsks() {} }\n")
            #expect(try files.at(rules).code.matches(of: #/static func ([A-Za-z]+)/#).count > 10, "the rules were not read")
            try Fence.wholeSet(files, offenders: [offender]) { files in
                let all = files.map(\.code).joined(separator: "\n")
                return try files.at(rules).code.matches(of: #/static func ([A-Za-z]+)/#).map { String($0.1) }
                    .filter { all.components(separatedBy: "\($0)(").count - 1 < 2 }.map { "\($0) has no caller" }
            }
        }

        /// A place on estimated durations is true on this device alone.
        @Test("the kept place of an estimated part stays in its store: no sync names its table")
        func theEstimatedPlaceStaysHere() throws {
            let own: Set<String> = ["Sources/Providers/EstimatedPlace.swift", "Sources/Storage/KeyedRowStore.swift"]
            let offenders = ["let rows = RowKeeper(database: db, table: .estimatedPlace, label: x)", "send(\"estimated_place\")"]
                .map { TreeFile(path: "Sources/Networking/X.swift", text: $0) }
            Fence.eachFile(try Tree.shared.sources().filter { !own.contains($0.path) }, offenders: offenders) { file in
                // The case of the table, not the player's store of the places.
                (file.code.contains(#/\.estimatedPlace\b/#.wordBoundaryKind(.simple)) ? ["names the table"] : [])
                    + (file.code.contains("estimated_place") ? ["names the table by its text"] : [])
            }
            #expect(try Tree.shared.file("Sources/Storage/KeyedRowStore.swift").code.contains("estimated_place"))
        }
    }
}
