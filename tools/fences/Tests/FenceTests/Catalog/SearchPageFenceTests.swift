// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// The page of the search finds; which sources there are, how the deck
    /// is built is decided behind the door; which tiles it has, by its rule
    /// (`CatalogDecisionFenceTests`).
    @Suite struct SearchPageFenceTests {
        static let behindTheDoor = [
            "AppSession.shared", "ITunesDirectory(", "PodcastIndexDirectory(", "FreeCatalogProvider.shared",
            "RadioProvider.shared", "PodcastSubscriptions.shared",
            "PodcastAutoContinue.allShows", "LibraryViewModel.authorGroups", "LibraryViewModel.genreGroups", "Task.detached",
        ]

        @Test("no page of the search asks a source or builds the deck itself")
        func thePageAsksOnlyTheDoor() throws {
            let pages = try Tree.shared.files(in: ["Sources/Views"]).filter { $0.name.hasPrefix("Search") }
            #expect(pages.contains { $0.name == "SearchScreen.swift" }, "the page of the search was not read")
            let offenders = Self.behindTheDoor.map { TreeFile(path: "Sources/Views/SearchX.swift", text: "let x = \($0)") }
            Fence.eachFile(pages, offenders: offenders) { file in
                Self.behindTheDoor.filter(file.code.contains).map { "reaches past the door: \($0)" }
            }
        }

        /// The kind of a hit decides where it leads (`SearchRouting`), what
        /// its row shows and whether its page is one of the books tab.
        @Test("nobody else decides by the kind of a hit")
        func theKindIsAskedInItsPlaces() throws {
            let own: Set<String> = ["Sources/Models/SearchTarget.swift", "Sources/Views/SearchScreen.swift", "Sources/Views/FeedArtwork.swift"]
            let offender = TreeFile(path: "Sources/Views/X.swift", text: "switch result.kind {\ncase .book: open()\ndefault: break }")
            Fence.eachFile(try Tree.shared.sources().filter { !own.contains($0.path) }, offenders: [offender]) { file in
                file.code.contains("switch result.kind") ? ["decides where a hit leads"] : []
            }
        }

        /// The scopes take the tabs' place in the side column, so nothing but
        /// the full player and the two sheets takes the column away.
        @Test("the side column stays while the search is open")
        func theColumnStaysInTheSearch() throws {
            let screen = try Tree.shared.file("Sources/Views/LibraryView.swift")
            Fence.eachFile([screen], offenders: [
                screen.replacing("!showSettings, !showQueueSheet", with: "!isShowingSearch, !showSettings, !showQueueSheet"),
            ]) { file in
                file.squeezed.ranges(of: "if tabBarPlacement.isSide, !isShowingFullPlayer, !showSettings, !showQueueSheet {").count == 1
                    ? [] : ["the column asks for more than the full player and the sheets"]
            }
        }

        /// A root set without the forget brings a search set aside back over
        /// Home; set before it, the fall of the depth may.
        @Test("the one place that sets a root forgets the search set aside first")
        func theRootForgetsFirst() throws {
            let screen = try Tree.shared.file("Sources/Views/LibraryView.swift")
            let forget = "        searchReturn.forget()\n", root = "        navigationPaths[type] = NavigationPath()\n"
            Fence.eachFile([screen], offenders: [
                screen.replacing(forget + root, with: root + forget), screen.replacing(forget + root, with: root),
            ]) { file in
                file.squeezed.contains("private func returnToRoot(_ type: MediaType) { searchReturn.forget() navigationPaths[type] = NavigationPath() }")
                    ? [] : ["a root is set before the search set aside is forgotten"]
            }
        }

        /// A section copied per entry makes the build quadratic in the size
        /// of a letter.
        @Test("no row of the deck is built by copying what stands per entry")
        func nothingIsCopiedPerEntry() throws {
            let builders = try Tree.shared.sources().filter { $0.name.hasPrefix("SearchDeck") }
            let offender = TreeFile(path: "Sources/ViewModels/SearchDeckX.swift",
                                    text: "sections[last] = Section(letter: letter, entries: sections[last].entries + [entry])")
            Fence.eachFile(builders, offenders: [offender]) { file in
                file.squeezed.matches(of: #/\]\.\w+ \+ \[/#).map { "copies what stands: \($0.output)" }
            }
        }
    }

    @Suite struct CatalogTileRightsFenceTests {
        /// The archive's notice stands once at the top of every surface of
        /// archive.org, the statement of a title on its page.
        @Test("no tile of a catalogue carries a rights capsule")
        func noTileCarriesARightsCapsule() throws {
            let offenders = ["MediaTile(title: t, badgeText: entry.ccLicense)", "var hidesUnstatedRights = true"]
                .map { TreeFile(path: "Sources/Views/X.swift", text: $0) }
                + [TreeFile(path: "Sources/Views/FeedArtwork.swift", text: "FeedArtwork(url: u, badgeText: rights)")]
            Fence.eachFile(try Tree.shared.sources(), offenders: offenders) { file in
                let forms = ["badgeText: entry.ccLicense", "hidesUnstatedRights"]
                    + (file.name == "FeedArtwork.swift" ? ["badgeText"] : [])
                return forms.filter(file.code.contains).map { "puts a rights capsule on a tile: \($0)" }
            }
        }
    }
}
