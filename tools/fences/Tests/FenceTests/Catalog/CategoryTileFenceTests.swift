// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// One tile and one deck for every surface that shows entry points.
    @Suite struct CategoryTileFenceTests {
        /// The files that say the state of one title. Every other text is
        /// the name of a list.
        static let states: Set<String> = [
            "Sources/Views/CoverBadge.swift", "Sources/Views/CoverGlyphStack.swift",
            "Sources/Views/DetailHeader.swift", "Sources/ViewModels/LibraryViewModel.swift",
        ]

        /// Two fixed columns cut a short title at the accessibility sizes. A
        /// file that builds tiles, or hands entries to the deck, takes the
        /// columns of every grid from the one rule.
        @Test("every grid in a file with category tiles asks the one column rule")
        func everyTileGridTakesTheOneColumnRule() throws {
            let files = try Tree.shared.sources()
            let radio = try files.at("Sources/Views/Radio/RadioView.swift")
            Fence.eachFile(files, offenders: [
                radio.appending("\nlet grid = LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) { tiles }"),
                try files.at("Sources/Views/SearchScreen.swift")
                    .replacing("CategoryDeckGrid.columns(for: typeSize)", with: "[GridItem(.flexible())]"),
            ]) { file in
                let code = file.code
                guard code.contains("CategoryTile(") || code.contains("CategoryDeckEntry(") else { return [] }
                let grids = code.components(separatedBy: "LazyVGrid(").count - 1
                let ruled = code.components(separatedBy: "olumns(for: typeSize)").count - 1
                return grids == ruled ? [] : ["\(grids) grids, \(ruled) ask the rule"]
            }
        }

        /// The six entries of the own music library on the music tab.
        static let libraryEntries = OneDecision(
            "MusicLibraryEntry.all(",
            in: "Sources/Views/Music/MusicNavigation.swift",
            askedIn: ["Sources/Views/Music/MusicView.swift": ["MusicLibraryEntry.all(artists: vm.artists, albumCount: vm.albums.count, playlists: sortedPlaylists, playlistCount: vm.playlists.count + musicLists.count, downloaded: downloaded)"]])

        @Test("the music tab takes the entries of its library from the one rule, with what it has loaded")
        func theTabTakesTheOneRule() throws {
            try Fence.decision(Self.libraryEntries, in: Tree.shared.sources())
        }

        /// Both hosts of the library entries draw the one deck from their
        /// rule, and the deck gives each tile the handle of its entry, which
        /// the journeys build from the id.
        @Test("the search page and the music tab draw the one deck, and each tile takes the handle of its entry")
        func bothHostsDrawTheOneDeck() throws {
            let needed = [
                ("SearchScreen.swift", "SearchDeckTiles .tiles(scope: scope, counts: counts) .map {"),
                ("SearchScreen.swift", "CategoryDeckGrid(entries: entries(withDownloads))"),
                ("MusicView.swift", "MusicLibraryDeck(entries: libraryEntries(downloaded:))"),
                ("MusicView.swift", "CategoryDeckGrid(entries: entries(MediaFamily.musicCount(in: downloadStock.downloadedItemIds)))"),
                // The step from the entry to its tile loses nothing.
                ("MusicView.swift", "CategoryDeckEntry(id: entry.route.accessibilityId, title: entry.title, systemImage: entry.systemImage, count: entry.count, accessibilityId: entry.route.accessibilityId) { pushRoute(entry.route) }"),
                ("CategoryTile.swift", "accessibilityId: entry.handle,"),
            ]
            let files = try Tree.shared.files(["Sources/Views/SearchScreen.swift", "Sources/Views/Music/MusicView.swift",
                                               "Sources/Views/CategoryTile.swift"])
            Fence.eachFile(files, offenders: [
                try files.at("Sources/Views/SearchScreen.swift").replacing("CategoryDeckGrid(entries: entries(withDownloads))", with: "EmptyView()"),
                try files.at("Sources/Views/Music/MusicView.swift").replacing("CategoryDeckGrid(entries: entries(", with: "browseRow(entries("),
                try files.at("Sources/Views/Music/MusicView.swift").replacing("count: entry.count, accessibilityId: entry.route.accessibilityId", with: "count: nil, accessibilityId: entry.route.accessibilityId"),
                try files.at("Sources/Views/CategoryTile.swift").replacing("accessibilityId: entry.handle,", with: "accessibilityId: entry.id,"),
            ]) { file in
                needed.filter { $0.0 == file.name && !file.squeezed.contains($0.1) }.map { "no longer says \($0.1)" }
            }
        }

        /// The book's card and the catalogue's menus offer the chain. Both
        /// take the one button, which decides whether there is one.
        @Test("only the chain button says Add Chapter")
        func theChainHasOneButton() throws {
            let files = try Tree.shared.sources()
            let button = "Sources/Views/ChapterChainButton.swift"
            #expect(try files.at(button).code.contains("Text(\"Add Chapter\")"), "the button says other words")
            #expect(files.filter { $0.path != button && $0.code.contains("ChapterChainButton(") }.count >= 2,
                    "a card or a menu lost its chain")
            Fence.eachFile(files, offenders: [
                try files.at("Sources/Views/BookGridComponents.swift").appending("\nlet chain = Text(\"Add Chapter\")"),
                try files.at("Sources/Views/TabContentLayout.swift").appending("\nlet chain = Label(\"Add Chapter\", systemImage: \"plus\")"),
            ]) { file in
                file.path != button && file.code.contains("\"Add Chapter\"") ? ["says the words of the chain button"] : []
            }
        }

        @Test("only the state of a title is called Downloaded, a list has its own text")
        func aListIsNotCalledDownloaded() throws {
            let files = try Tree.shared.sources()
            Fence.eachFile(files, offenders: [
                try files.at("Sources/Views/PodcastsView.swift").replacing("Text(\"Downloads list\")", with: "Text(\"Downloaded\")"),
            ]) { file in
                guard !Self.states.contains(file.path) else { return [] }
                return file.code.contains("\"Downloaded\"") ? ["calls a list by the state of a title"] : []
            }
        }
    }
}
