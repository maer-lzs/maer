// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// Decisions of the catalogue and the search that fall in one function
    /// and are asked from other files, each call held whole.
    @Suite struct CatalogDecisionFenceTests {
        /// What a surface says of a stock that loads, stands or does not read.
        static let stocks = [
            OneDecision("KeptRead.placeholder(", in: "Sources/Models/KeptRead.swift", askedIn: [
                "Sources/Models/StockLane.swift": ["KeptRead.placeholder(read)"],
                "Sources/ViewModels/CatalogShelfEntries.swift": ["KeptRead.placeholder(read)"],
                "Sources/Views/CatalogSourcePage.swift": ["KeptRead.placeholder(stockService.read(source.rawValue))"],
                "Sources/Views/Music/ArchiveMusicPages.swift": [
                    "KeptRead.placeholder(stockService.read(area.key))",
                    "KeptRead.placeholder(stockService.read(key))",
                ],
                "Sources/Views/Music/GutenbergMusicRow.swift": [
                    "KeptRead.placeholder(read)",
                    "KeptRead.placeholder(stockService.read(CatalogSource.gutenberg.rawValue))",
                ],
            ]),
            OneDecision("KeptRead.entriesKey(", in: "Sources/Models/KeptRead.swift", askedIn: [
                "Sources/Views/CatalogSourcePage.swift": ["KeptRead.entriesKey(stockService.read(source.rawValue))"],
            ]),
            OneDecision(".awaitStock(", in: "Sources/ViewModels/CatalogStockService.swift", askedIn: [
                "Sources/ViewModels/CatalogSourceLoader.swift": [".awaitStock($0.rawValue)"],
                "Sources/Views/CatalogSourcePage.swift": [
                    ".awaitStock(source.rawValue)",
                    ".awaitStock(source.rawValue)",
                ],
                "Sources/Views/Music/ArchiveMusicPages.swift": [".awaitStock(area.key)"],
            ]),
        ]

        @Test("what a surface says of its stock, and that a pass waits for it, is decided in one place")
        func theStockDecisions() throws { try Self.hold(Self.stocks) }

        /// Which page a title opens and what stands on it.
        static let pages = [
            // A shared link carries no form a title was started in.
            OneDecision("PlayerSourceTargets.catalogPage(", in: "Sources/Views/PlayerSourceNavigation.swift", askedIn: [
                "Sources/ViewModels/SharedLinkOpener.swift": ["PlayerSourceTargets.catalogPage(itemId, markedForm: nil)"],
                "Sources/Views/FreeCatalogRows.swift": ["PlayerSourceTargets.catalogPage(itemId, markedForm: startedForm ?? unstartedForm)"],
                "Sources/Views/PlayerView.swift": ["PlayerSourceTargets.catalogPage(id, markedForm: ListeningStore.startedForm(id))"],
            ]),
            OneDecision("CatalogGenreAxis.pageShelves(", in: "Sources/Models/CatalogGenreAxis.swift", askedIn: [
                "Sources/Views/CatalogSourcePage.swift": ["CatalogGenreAxis.pageShelves(of: source)"],
            ]),
            // The end of a movement reads from the start, the page from where it stood.
            OneDecision("MusopenLoader.readsToEnd(", in: "Sources/ViewModels/MusopenLoader.swift", askedIn: [
                "Sources/ViewModels/PlayerCoordinator.swift": [
                    "MusopenLoader.readsToEnd()",
                    "MusopenLoader.readsToEnd()",
                ],
            ]),
            OneDecision("MusopenLoader.readAll(", in: "Sources/ViewModels/MusopenLoader.swift", askedIn: [
                "Sources/Views/Music/MusopenViews.swift": ["MusopenLoader.readAll(reading, using: clients)"],
            ]),
        ]

        @Test("the page of a title, its shelves and the reading of Musopen are decided in one place")
        func thePageDecisions() throws { try Self.hold(Self.pages) }

        /// Where a hit leads, what the deck shows, and what a failed
        /// question says.
        static let search = [
            OneDecision("SearchDoor.target(", in: "Sources/ViewModels/SearchDoor.swift", askedIn: [
                "Sources/Views/LibraryView.swift": ["SearchDoor.target(for: result)"],
            ]),
            OneDecision("SearchDoor.deck(", in: "Sources/ViewModels/SearchDoor.swift", askedIn: [
                "Sources/Views/SearchScreen.swift": ["SearchDoor.deck(entries: libraryViewModel.entries)"],
            ]),
            OneDecision("SearchDeckTiles .tiles(", in: "Sources/Models/SearchDeckTiles.swift", askedIn: [
                "Sources/Views/SearchScreen.swift": ["SearchDeckTiles .tiles(scope: scope, counts: counts)"],
            ]),
            OneDecision(".ofArtists(", in: "Sources/ViewModels/SearchDeck.swift", askedIn: [
                "Sources/Views/SearchScreen.swift": [".ofArtists(artists)"],
            ]),
            OneDecision(".ofShows(", in: "Sources/ViewModels/SearchDeck.swift", askedIn: [
                "Sources/Views/SearchScreen.swift": [".ofShows(hits, of: genre)"],
            ]),
        ]

        @Test("where a hit leads, the tiles of the deck and what a failed question says are decided in one place")
        func theSearchDecisions() throws { try Self.hold(Self.search) }

        /// What is said and asked when a source does not answer.
        static let outages = [
            OneDecision("ShelvesFailedLine.isShown(", in: "Sources/Views/ShelvesFailedLine.swift", askedIn: [
                "Sources/Views/CatalogSourcePage.swift": ["ShelvesFailedLine.isShown(failed: shelfFailures.count)"],
                "Sources/Views/Music/ArchiveMusicPages.swift": ["ShelvesFailedLine.isShown(failed: shelfFailures.count)"],
                "Sources/Views/Music/MusicLibraryPages.swift": [
                    "ShelvesFailedLine.isShown(failed: shelfFailures.count)",
                ],
            ]),
            OneDecision("GutenbergMirror.address(", in: "Sources/Networking/GutenbergMirror.swift", askedIn: [
                "Sources/Networking/FileDownloader.swift": ["GutenbergMirror.address(for: url)"],
                "Sources/Networking/GutenbergWorks.swift": ["GutenbergMirror.address(for: url)"],
            ]),
            OneDecision("GutenbergMirrorStep.next(", in: "Sources/Models/GutenbergRoute.swift", askedIn: [
                "Sources/ViewModels/PlayerViewModel.swift": ["GutenbergMirrorStep.next(asked: asked, now: self.mirrorMoment(), down: down)"],
            ]),
            OneDecision("RadioStore.showsStaleLine(", in: "Sources/Models/RadioModels.swift", askedIn: [
                "Sources/Views/Radio/RadioView.swift": ["RadioStore.showsStaleLine(after: step)"],
            ]),
            OneDecision("RadioFailureLine.sentence(", in: "Sources/Models/RadioModels.swift", askedIn: [
                "Sources/Views/Radio/RadioView.swift": ["RadioFailureLine.sentence(online: isOnline, code: code)"],
            ]),
        ]

        @Test("what is said and asked when a source does not answer is decided in one place")
        func theOutageDecisions() throws { try Self.hold(Self.outages) }

        private static func hold(_ decisions: [OneDecision], sourceLocation: SourceLocation = #_sourceLocation) throws {
            let files = try Tree.shared.sources()
            for decision in decisions { try Fence.decision(decision, in: files, sourceLocation: sourceLocation) }
        }
    }
}
