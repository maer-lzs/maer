// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The tabs draw Browse by one rule, from the sections of its one page.
    @Suite struct BrowseFenceTests {
        /// The media tabs that carry Browse, with the area each shows.
        static let tabs = ["Sources/Views/LibraryView.swift": "books",
                           "Sources/Views/Music/MusicView.swift": "music",
                           "Sources/Views/PodcastsView.swift": "podcasts"]

        @Test("every media tab asks the rule for its form and draws its row from the sections of its area")
        func everyTabTakesTheRule() throws {
            let offender = try Tree.shared.file("Sources/Views/PodcastsView.swift")
                .replacing("BrowsePage.rowTiles(in: .podcasts)", with: "BrowsePage.rowTiles(in: .music)")
            try Fence.eachFile(try Tree.shared.files(Self.tabs.keys.sorted()), offenders: [offender]) { file in
                let area = Self.tabs[file.path] ?? ""
                let code = file.code.filter { !$0.isWhitespace }
                return [("switchTabBrowse.form(hasStock:", "decides its form elsewhere"),
                        ("BrowsePage.rowTiles(in:.\(area))", "builds its row past the page's sections"),
                        ("area:.\(area))", "draws no Browse row of its area"),
                        ("OpenCatalogsHeading()", "shows its sections without the heading")]
                    .filter { !code.contains($0.0) }.map(\.1)
            }
        }

        /// Where a source leads falls in `BrowseDestination` alone: whoever
        /// asks it hands on the section it draws, never a fixed one.
        @Test("where a source on Browse leads is asked for the section that is drawn")
        func theDestinationIsAskedForTheDrawnSection() throws {
            let fixed = TreeFile(path: "Sources/Views/BrowseRow.swift", text: "switch BrowseDestination.of(.charts) {")
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [fixed]) { files in
                let asked = files.flatMap { file in
                    file.squeezed.matches(of: #/BrowseDestination\.of\(([^)]*)\)/#).map { (file.path, String($0.output.1)) }
                }
                if asked.isEmpty { return ["nobody asks where a source leads"] }
                return asked.filter { $0.1 != "section" }.map { "\($0.0) asks for \($0.1)" }
            }
        }

        /// A part drawn at opacity 0 keeps its room and stays in the
        /// accessibility tree: whoever hides it says so there too, by the
        /// same condition (`takesInput` does both).
        @Test("what is hidden from the eye is not read aloud either")
        func whatIsHiddenIsNotRead() throws {
            let read = TreeFile(path: "Sources/Views/X.swift", text: "Text(title).opacity(continued ? 0 : 1).padding()")
            let other = TreeFile(path: "Sources/Views/X.swift", text: "Text(title).opacity(a.contains(b) ? 0 : 1).accessibilityHidden(c)")
            let files = try Tree.shared.sources().filter { $0.code.contains("? 0 : 1)") }
            Fence.eachFile(files, offenders: [read, other]) { file in
                file.code.filter { !$0.isWhitespace }.components(separatedBy: ".opacity(").dropFirst().compactMap { piece in
                    guard let end = piece.range(of: "?0:1)") else { return nil }
                    let condition = piece[..<end.lowerBound]
                    // An opacity of another form before a later condition.
                    guard condition.count(where: { $0 == "(" }) == condition.count(where: { $0 == ")" }) else { return nil }
                    let next = piece[end.upperBound...]
                    return next.hasPrefix(".accessibilityHidden(\(condition))") || next.hasPrefix(".takesInput(!\(condition))")
                        ? nil : "hides by \(condition) for the eye alone"
                }
            }
        }

        @Test("a view that is given a destination opens it")
        func everyDestinationIsOpened() throws {
            let dead = TreeFile(path: "Sources/Views/X.swift", text: "let destination: Destination\nvar body: some View { Button {} label: { card } }")
            let files = try Tree.shared.sources().filter { $0.code.contains(#/(?:let|var) destination: Destination\b/#.wordBoundaryKind(.simple)) }
            Fence.eachFile(files, offenders: [dead]) { file in
                let given = file.code.matches(of: #/(?:let|var) destination: Destination\b/#.wordBoundaryKind(.simple)).count
                let opened = file.squeezed.components(separatedBy: "NavigationLink(value: destination)").count - 1
                return opened < given ? ["\(given) destinations given, \(opened) opened"] : []
            }
        }

        /// The tile of a feed and the tile of a source ask the same door, so
        /// a feed asked by one is known to the other.
        @Test("the image of a feed is looked up at one place, for the tile of a feed and the tile of a source")
        func theFeedImageHasOneLookup() throws {
            let doors = ["FeedArtwork.swift": 2, "BrowseRow.swift": 1]
            let past = TreeFile(path: "Sources/Views/X.swift", text: "await FeedArtworkService.shared.artworkURL(feedURL: feed)")
            let dead = TreeFile(path: "Sources/Views/BrowseRow.swift", text: "var imageOf: @Sendable (String) async -> URL? = { _ in nil }")
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [past, dead]) { files in
                files.filter { $0.name != "FeedArtwork.swift" && $0.code.contains("FeedArtworkService.shared.artworkURL(") }
                    .map { "\($0.path) asks past the lookup" }
                    + StockDrift.findings(counts: Dictionary(files.map { ($0.name, $0.code.components(separatedBy: "channelImage(feedURL:").count - 1) },
                                                             uniquingKeysWith: +), stock: doors)
            }
        }

        @Test("the tile of a source carries the name a journey finds it by")
        func aSourceTileHasItsHandle() throws {
            let bare = TreeFile(path: "Sources/Views/X.swift", text: "BrowseSourceTile(name: name, destination: route)")
            let files = try Tree.shared.sources().filter { $0.code.contains("BrowseSourceTile(name:") }
            Fence.eachFile(files, offenders: [bare]) { file in
                file.code.contains(".accessibilityIdentifier(\"browse-source-\\(section.rawValue)\")") ? [] : ["a tile without its name"]
            }
        }
    }
}
