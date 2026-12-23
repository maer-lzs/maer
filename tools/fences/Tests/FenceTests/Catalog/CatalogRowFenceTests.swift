// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Reading the rows of the catalogue store starts their load. The stored
    /// rows behind that getter answer without starting anything, so a surface
    /// that reads them stays empty.
    @Suite struct CatalogRowFenceTests {
        static let store = "Sources/ViewModels/FreeCatalogStore.swift"

        @Test("only the store reads its stored rows, every surface goes through the loading getter")
        func theStoredRowsStayInTheStore() throws {
            let surfaces = try Tree.shared.shipped().filter { $0.path != Self.store }
            let offenders = ["ForEach(freeCatalogStore.storedRows.freeMusic) { item in }", "let rows = store.storedSourceRows"]
                .map { TreeFile(path: "Sources/Views/X.swift", text: $0) }
            Fence.eachFile(surfaces, offenders: offenders) { file in
                ["storedRows", "storedSourceRows"].filter(file.code.contains).map { "reads \($0)" }
            }
            // The names are the store's own; a renamed store would leave the rule without its thing.
            let own = try Tree.shared.file(Self.store).code
            #expect(own.contains("var storedRows") && own.contains("var storedSourceRows"), "the store has no stored rows by these names")
        }

        /// How many tracks an archive title may have depends on whether it is
        /// a series. The detail and the songs of an album ask the one bound
        /// (`archiveTrackCountPlausible`), which alone asks for the series.
        @Test("the bound of an archive title is chosen in one place")
        func theBoundOfAnArchiveTitleHasOnePlace() throws {
            let homes: Set<String> = ["Sources/Models/ArchiveItemForm.swift", "Sources/Models/FreeCatalog.swift"]
            let files = try Tree.shared.sources()
            for home in homes.sorted() {
                #expect(try files.at(home).code.contains("isCuratedSeriesCollection("), "\(home) no longer holds the question")
            }
            Fence.eachFile(files, offenders: [
                try files.at("Sources/Providers/FreeCatalogProvider.swift")
                    .appending("\nlet cap = ArchiveItemForm.isCuratedSeriesCollection(collections: c) ? 1_000 : 200"),
            ]) { file in
                !homes.contains(file.path) && file.code.contains("isCuratedSeriesCollection(") ? ["asks for the series beside the bound"] : []
            }
        }

        /// A row of tiles over one of the store's rows, also behind a mix or
        /// with a member behind it (`rows.freeMusic.prefix(3)`).
        static let drawnRow = Pattern(#"[tT]ileRow\((?:[\w.]+\( ?)?(?:\w+\.)*rows\.(freeMusic|netlabels|tabBooks)\b"#)

        /// Two rows of one source on one surface stand under two conditions,
        /// and the switch of the one does not reach the other.
        @Test("each catalogue row is drawn once a file")
        func eachRowOnceAFile() throws {
            let offenders = [
                "freeTileRow(store.rows.freeMusic)\nfreeTileRow(CatalogMix.ordered(rows.freeMusic, for: .musicTab))",
                "freeTileRow(rows.netlabels.shuffled())\nfreeTileRow(store.rows.netlabels)",
            ].map { TreeFile.planted($0) }
            Fence.eachFile(try Tree.shared.shipped(), offenders: offenders) { file in
                let drawn = Self.drawnRow.matches(in: file.squeezed).map { $0[1] }
                return Dictionary(grouping: drawn, by: { $0 }).filter { $0.value.count > 1 }
                    .map { "draws rows.\($0.key) \($0.value.count) times" }.sorted()
            }
        }
    }
}
