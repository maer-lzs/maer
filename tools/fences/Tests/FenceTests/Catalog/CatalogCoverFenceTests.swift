// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Who asks for which form of a cover, and who may leave a title out for
    /// want of one.
    @Suite struct CatalogCoverFenceTests {
        /// A gate that goes to the network next skips the kept copy of an
        /// invalidated cover; every other reader shows it.
        @Test("only the picture door and its cache ask past the kept copy of a cover")
        func onlyNetworkGatesSkipTheKeptCopy() throws {
            let gates: Set<String> = ["Artwork.swift", "ImageCache.swift"]
            let reader = TreeFile(path: "Sources/Views/X.swift", text: "let a = await cache.image(for: url, allowKept: false)")
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [reader]) { files in
                let skipping = Set(files.filter { $0.code.contains("allowKept: false") }.map(\.name))
                return skipping.symmetricDifference(gates).sorted().map {
                    gates.contains($0) ? "\($0) no longer skips the kept copy" : "\($0) skips the kept copy"
                }
            }
        }

        /// Every place that names `largeCoverURL`, with how often: the large
        /// views ask it once each, the path that carries the question names it
        /// where it declares, routes and answers it. A grid or a row that asks
        /// it, or a large view that asks it a second time, changes a count.
        static let largeCoverStock: [String: (count: Int, reason: String)] = [
            "BookDetailScreen.swift": (1, reason: "the hero cover of a title's page"),
            "BookGridComponents.swift": (1, reason: "a cell that stands large on the page of an author or a series"),
            "PlayerScreen.swift": (1, reason: "the full player's cover"),
            "PlayerViewModel+NowPlaying.swift": (4, reason: "the lock screen's cover, a LibriVox book's fallback without a feed cover, the kept picture it shows while the feed is asked, and the entry's cover when a song's own does not load"),
            "MusicAlbumView.swift": (1, reason: "the album page's cover"),
            "CatalogSourcePage.swift": (1, reason: "the head of an archive release or series page"),
            "AudioProvider.swift": (2, reason: "the requirement and its default"),
            "AppSession.swift": (2, reason: "the routing function and its call into the provider"),
            "ItemRouterEnvironment.swift": (3, reason: "the closure, its live answer and the empty router"),
            "FreeCatalogProvider.swift": (1, reason: "the catalogue's answer"),
            "APIClient.swift": (1, reason: "the Audiobookshelf answer, the unscaled cover"),
            "ABSPodcastProvider.swift": (2, reason: "the podcast answer and its call to the show's cover"),
            "DownloadManager.swift": (3, reason: "a download keeps, sweeps and forgets the large cover"),
        ]

        @Test("only the large views ask for the large cover, each exactly as often as counted")
        func onlyTheLargeViewsAskTheLargeCover() throws {
            let grid = TreeFile(path: "Sources/Views/X.swift", text: "Tile(cover: router.largeCoverURL(item.id))")
            let twice = try Tree.shared.file("Sources/Views/PlayerScreen.swift").appending("\nlet again = router.largeCoverURL(item.id)\n")
            try Fence.wholeSet(try Tree.shared.sources(), offenders: [grid, twice]) { files in
                let counts = Dictionary(files.map { ($0.name, $0.code.components(separatedBy: "largeCoverURL").count - 1) }, uniquingKeysWith: +)
                return StockDrift.findings(counts: counts, stock: Self.largeCoverStock.mapValues(\.count))
            }
        }

        /// The builders of browse pages and shelves; the search is none.
        static let builders = ["CatalogShelfEntries", "FreeCatalogLoader", "ArchiveMusicLoader", "JamendoLoader", "CatalogSourceLoader"]
            .map { "Sources/ViewModels/\($0).swift" }

        @Test("every entry a browse builder makes passes the cover rule")
        func theBuildersFilter() throws {
            let bare = TreeFile(path: Self.builders[0], text: "let items = docs.compactMap { register.remember(popular: $0) }")
            let empty = TreeFile(path: Self.builders[1], text: "enum FreeCatalogLoader {}")
            try Fence.eachFile(try Tree.shared.files(Self.builders), offenders: [bare, empty]) { file in
                let write = #/\.remember\(\s*(?:popular|gutenberg|book|track)\s*:/#
                let writes = file.codeLines.filter { $0.firstMatch(of: write) != nil }
                if writes.isEmpty { return ["no entry is made here"] }
                return writes.filter { !$0.contains("CatalogCoverRule.browsable(") }.map { $0.trimmingCharacters(in: .whitespaces) }
            }
        }

        /// The search keeps every title, and a tile on screen stays where it is.
        @Test("nobody but the builders asks the cover rule or leaves a title out")
        func onlyTheBuildersLeaveATitleOut() throws {
            let search = TreeFile(path: "Sources/ViewModels/GlobalSearchModel.swift", text: "return CatalogCoverRule.browsable(items, register: provider)")
            let home = "Sources/ViewModels/CatalogBrowseCovers.swift"
            let files = try Tree.shared.sources().filter { !Self.builders.contains($0.path) && $0.path != home }
            let tile = TreeFile(path: "Sources/Views/FeedArtwork.swift", text: "if AbsentCovers.contains(url) { EmptyView() }")
            Fence.eachFile(files, offenders: [search, tile]) { file in
                (file.code.contains("browsable(") ? ["asks the cover rule"] : [])
                    + (file.name == "FeedArtwork.swift" && file.code.contains("AbsentCovers") ? ["a tile on screen leaves for want of a cover"] : [])
            }
        }
    }
}
