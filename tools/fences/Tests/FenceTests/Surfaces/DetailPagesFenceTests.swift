// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Every page that builds the one head (`DetailHeader`) keeps the rest
    /// of the form too: the frame at the fold, the cover as a card, the one
    /// main button, no title and no editing in the top bar, one menu.
    @Suite struct DetailPagesFenceTests {
        static let head = "Sources/Views/DetailHeader.swift"

        /// What a page may do beside the form, with its reason.
        static let folder = "Sources/Views/Podcasts/PodcastFolderViews.swift"
        static let otherTitles: [String: (count: Int, reason: String)] = [
            "Sources/Views/BookDetailScreen.swift": (1, "the book's chapter list"),
            "Sources/Views/Music/MusicBrowseViews.swift": (2, "the artist and playlist lists"),
            "Sources/Views/CatalogSourcePage.swift": (3, "the catalog's source, popular and shelf pages"),
            "Sources/Views/Music/MusicLibraryPages.swift": (8, "the music library's list pages"),
            folder: (2, "the page of all folders, and the folder's own page, which names itself in the bar as well"),
        ]
        /// A page of the head without a frame at the fold.
        static let unframed: [String: String] = [folder: "the folder's page stands in one column"]

        static func count(_ needle: String, _ file: TreeFile) -> Int { file.squeezed.components(separatedBy: needle).count - 1 }

        static func pages(_ files: [TreeFile]) -> [TreeFile] {
            files.filter { $0.path != head && count("DetailHeader(", $0) > 0 }
        }

        static func findings(_ page: TreeFile) -> [String] {
            var found: [String] = []
            let frames = ["FoldColumns {", "DetailListColumns {", "DetailScrollColumns("].map { count($0, page) }.reduce(0, +)
            if frames != (unframed[page.path] == nil ? 1 : 0) { found.append("\(frames) frames at the fold") }
            if count(".coverCard()", page) != 1 { found.append("the cover stands without the one card") }
            if count("untitledDetailPage()", page) != (page.path == folder ? 0 : 1) { found.append("the page names itself in the top bar") }
            for (needle, what) in [("DetailHeader(title: nil", "the head goes unnamed"), ("EditButton()", "editing stands in the top bar"),
                                   (".borderedProminent", "a second form of the main button"), ("playCapsule", "the capsule as main button"),
                                   ("HStack(spacing: 18)", "a link row of its own"), ("corner: 16)", "a corner of its own"),
                                   ("radius: 14, y: 6)", "a shadow of its own"), ("detailHeaderRoom", "the room for a large cover in one column"),
                                   ("titleBlock(alignment:", "the title's alignment set by the page")] where count(needle, page) > 0 {
                found.append(what)
            }
            return found
        }

        @Test("every page with the one head keeps the form of a detail page")
        func everyHeadedPageKeepsTheForm() throws {
            let pages = Self.pages(try Tree.shared.sources())
            #expect(pages.count >= 9, "the fence found only \(pages.map(\.path))")
            let show = try pages.at("Sources/Views/Podcasts/PodcastShowView.swift")
            Fence.eachFile(pages, offenders: [
                show.replacing("DetailListColumns {", with: "VStack {"), show.replacing(".coverCard()", with: ""),
                show.replacing(".untitledDetailPage()", with: ".navigationTitle(show.title)"),
                show.appending("\nEditButton()"), show.appending("\n.buttonStyle(.borderedProminent)"),
            ], rule: Self.findings)
        }

        /// What each file holds, without the files that hold nothing.
        static func counts(_ files: [TreeFile], _ count: (TreeFile) -> Int) -> [String: Int] {
            files.reduce(into: [:]) { found, file in
                let number = count(file)
                if number > 0 { found[file.path] = number }
            }
        }

        @Test("a title in the top bar stands only on the other pages of a headed page's file, each with its reason; a page without a frame still has a head")
        func everyTitleInTheBarIsNamed() throws {
            let pages = Self.pages(try Tree.shared.sources())
            let show = try pages.at("Sources/Views/Podcasts/PodcastShowView.swift")
            let book = try pages.at("Sources/Views/BookDetailScreen.swift")
            let folder = try pages.at(Self.folder)
            Fence.wholeSet(pages, offenders: [
                show.appending("\n.navigationTitle(show.title)"), book.replacing(".navigationTitle(", with: ".title("),
                folder.replacing("DetailHeader(", with: "OwnHead("),
            ]) { files in
                let headed = Self.pages(files)
                return StockDrift.findings(counts: Self.counts(headed) { Self.count(".navigationTitle(", $0) }, stock: Self.otherTitles.mapValues(\.count))
                    + Self.unframed.keys.filter { path in !headed.contains { $0.path == path } }.map { "\($0) has no head, take it out of the pages without a frame" }
            }
        }

        // STOCK WITHOUT SINGLE REASONS: an inventory compared for equality,
        // one reason for every entry.
        /// The heads, main buttons and link rows per page: a page that loses
        /// one draws its own.
        static let stock: [String: (heads: Int, buttons: Int, links: Int)] = [
            "Sources/Views/BookDetailScreen.swift": (3, 2, 0), "Sources/Views/Music/MusicAlbumView.swift": (1, 2, 0),
            "Sources/Views/Music/MusicBrowseViews.swift": (1, 0, 0), "Sources/Views/Podcasts/PodcastShowView.swift": (1, 0, 1),
            "Sources/Views/Podcasts/PodcastEpisodeDetailView.swift": (1, 1, 1), "Sources/Views/Radio/RadioStationDetailView.swift": (1, 1, 1),
            "Sources/Views/CatalogSourcePage.swift": (1, 1, 0), "Sources/Views/Music/MusicLibraryPages.swift": (1, 1, 0),
            folder: (1, 1, 0),
        ]

        @Test("every detail page builds its head, its main button and its links through the one component")
        func everyPageTakesTheOneHead() throws {
            let files = try Tree.shared.sources().filter { $0.path != Self.head }
            let album = try files.at("Sources/Views/Music/MusicAlbumView.swift")
            Fence.wholeSet(files, offenders: [album.replacing("DetailHeader(", with: "OwnHead("), album.replacing("DetailMainButton(", with: "OwnButton("),
                                              TreeFile(path: "Sources/Views/X.swift", text: "DetailLinkRow { Text(\"x\") }")]) { files in
                var found: [String: (Int, Int, Int)] = [:]
                for file in files where file.path.hasPrefix("Sources/Views/") {
                    let parts = (Self.count("DetailHeader(", file), Self.count("DetailMainButton(", file), Self.count("DetailLinkRow {", file))
                    if parts != (0, 0, 0) { found[file.path] = parts }
                }
                return Set(found.keys).union(Self.stock.keys).sorted().compactMap { path in
                    let (has, says) = (found[path] ?? (0, 0, 0), Self.stock[path].map { ($0.heads, $0.buttons, $0.links) } ?? (0, 0, 0))
                    return has == says ? nil : "\(path) builds \(has) heads, buttons and link rows, the stock says \(says)"
                }
            }
        }

        // STOCK WITHOUT SINGLE REASONS: an inventory compared for equality,
        // one reason for every entry, the page's one menu; a file with two
        // holds two pages.
        /// How many menus a page builds in its top bar.
        static let menus: [String: Int] = [
            "Sources/Views/Music/MusicAlbumView.swift": 1, "Sources/Views/Podcasts/PodcastShowView.swift": 1,
            "Sources/Views/Podcasts/PodcastEpisodeDetailView.swift": 1, "Sources/Views/Music/ArchiveMusicPages.swift": 2,
            "Sources/Views/Music/MusicLibraryPages.swift": 2, "Sources/Views/CatalogSourcePage.swift": 2,
            "Sources/Views/BookDetailScreen.swift": 1, "Sources/Views/Radio/RadioStationDetailView.swift": 1, folder: 1,
        ]
        /// Builds the menu for the catalogue pages, no page of its own.
        static let menuBuilder = "Sources/Views/TabContentLayout.swift"

        @Test("a page has one place for its actions: the menu at the top, no control beside it")
        func aPageHasOnePlaceForItsActions() throws {
            let files = try Tree.shared.sources().filter { $0.path.hasPrefix("Sources/Views/") && $0.path != Self.menuBuilder }
            let show = try files.at("Sources/Views/Podcasts/PodcastShowView.swift")
            Fence.wholeSet(files, offenders: [show.appending("\nToolbarItem(placement: .topBarTrailing) {}"),
                                              TreeFile(path: "Sources/Views/X.swift", text: ".pageActions(\"x\") {}"),
                                              show.replacing(".pageActions(", with: ".ownActions(")]) { files in
                let built = Self.counts(files) { Self.count(".pageActions(", $0) + Self.count(".catalogShuffleActions", $0) }
                let beside = files.filter { file in
                    built[file.path] != nil && Self.count("ToolbarItem(", file) + Self.count("ToolbarItemGroup(", file) > 0
                }
                return StockDrift.findings(counts: built, stock: Self.menus).map { "menus: \($0)" }
                    + beside.map { "\($0.path) puts a control of its own in the top bar" }
            }
        }

        static let album = "Sources/Views/Music/MusicAlbumView.swift"

        /// The text of `file` from `start` to the next `end`.
        static func part(_ file: TreeFile, from start: String, to end: String) -> String {
            guard let from = file.squeezed.range(of: start) else { return "" }
            let rest = file.squeezed[from.upperBound...]
            return String(rest[..<(rest.range(of: end)?.lowerBound ?? rest.endIndex)])
        }

        @Test("a state in the head is no control: heart, ring and arrow stand in one view, and the album hands them to the lines of its head")
        func aStateIsNoControl() throws {
            let files = try Tree.shared.files([Self.head, Self.album])
            let (head, album) = (files[0], files[1])
            Fence.wholeSet(files, offenders: [
                head.replacing("Image(systemName: \"heart.fill\")", with: "Button(\"x\") {}; Image(systemName: \"heart.fill\")"),
                head.replacing("DownloadingRing(fraction: fraction)", with: "EmptyView()"),
                head.replacing("Image(systemName: DownloadedMark.symbol)", with: "Text(\"x\")"),
                album.replacing("AlbumHeadStates(", with: "EmptyStates("), album.appending("\nImage(systemName: \"heart.fill\")"),
            ]) { files in
                guard let head = files.first(where: { $0.path == Self.head }), let album = files.first(where: { $0.path == Self.album }) else { return ["a file is gone"] }
                let states = Self.part(head, from: "struct DetailStates: View {", to: " struct ")
                var found = ["Image(systemName: \"heart.fill\")", "DownloadingRing(fraction: fraction)",
                             "Image(systemName: DownloadedMark.symbol) .foregroundStyle(.secondary)"]
                    .filter { !states.contains($0) }.map { "the head draws no \($0)" }
                if states.contains("Button") || states.contains("onTapGesture") { found.append("a state took an action") }
                if !Self.part(album, from: "} lines: {", to: "} actions: {").contains("AlbumHeadStates(itemId: item.id, favorite: isAlbum && starred)") {
                    found.append("the album's states left its head")
                }
                if Self.count("\"heart.fill\"", album) + Self.count("DownloadRing(", album) > 0 { found.append("the album draws a state of its own") }
                return found
            }
        }

        @Test("a width a row of buttons needs grows with the type: every use of it is a scaled metric")
        func theNeedOfAButtonRowScales() throws {
            let files = try Tree.shared.sources().filter { $0.path.hasPrefix("Sources/Views/") && $0.code.contains("MinWidth") }
            Fence.eachFile(files, offenders: [TreeFile(path: "Sources/Views/X.swift", text: "private let need = DetailButtonRow.compactMinWidth")]) { file in
                let uses = file.squeezed.matches(of: /DetailButtonRow\.(?:sideBySide|compact)MinWidth/).count
                let scaled = file.squeezed.matches(of: /@ScaledMetric\(relativeTo: \.body\) private var \w+: CGFloat = DetailButtonRow\.(?:sideBySide|compact)MinWidth/).count
                return uses == scaled ? [] : ["\(uses - scaled) uses keep one width at every type size"]
            }
        }
    }
}
