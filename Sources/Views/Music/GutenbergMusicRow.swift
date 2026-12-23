// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// The music works of Project Gutenberg as one row from the kept stock
/// (`GutenbergMusic.lane`), the composer under each title: the art music on
/// the classical page, the rest on the music page. Without a kept stock, or
/// with the source off, the row is not there.
struct GutenbergMusicRow: View {
    @ObservedObject var playerCoordinator: PlayerCoordinator
    /// The page's own service of the kept stocks.
    @ObservedObject var stockService: CatalogStockService
    /// Art music (the classical page) or the rest (the music page).
    var classical = true

    var body: some View {
        let read = stockService.read(CatalogSource.gutenberg.rawValue)
        if AppStorageKeys.gutenbergSourceActive, KeptRead.placeholder(read) == .loading {
            // The stock still loads: the row says so instead of standing empty.
            ShelfPlaceholderRow(title: "Project Gutenberg")
        } else if AppStorageKeys.gutenbergSourceActive,
           let stock = stockService.stock(CatalogSource.gutenberg.rawValue) {
            let items = CatalogShelfEntries.gutenbergMusic(GutenbergMusic.lane(stock, rows: RowPreview.limit, on: Date(), classical: classical))
            if !items.isEmpty { row(of: items) }
        }
    }

    /// The heading onto the page of the same works, the sentence of their
    /// rights, the tiles.
    func row(of items: [LibraryItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RowHeading.entry(verbatim: "Project Gutenberg", destination: MusicRoute.gutenbergMusic(classical: classical))
                .accessibilityIdentifier(classical ? "classical-gutenberg-section" : "music-gutenberg-section")
            Text(GutenbergMusic.rightsNotice)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(items) { item in
                        GutenbergMusicTile(item: item, playerCoordinator: playerCoordinator)
                            .cardRowSlot(spacing: 14)
                    }
                }
                .padding(.horizontal)
            }
            .rowReachesUnderSideColumn()
        }
    }
}

/// Every music work of Project Gutenberg, behind the row of the classical
/// page: the sentence of the row, then all works in popularity order.
struct GutenbergMusicPage: View {
    @ObservedObject var playerCoordinator: PlayerCoordinator
    @ObservedObject var stockService: CatalogStockService
    /// Art music (the classical page) or the rest (the music page).
    let classical: Bool
    private let columns = CoverGridLayout.columns

    var body: some View {
        // A stock that still loads is asked first: it is no empty page.
        let loads = KeptRead.placeholder(stockService.read(CatalogSource.gutenberg.rawValue)) == .loading
        let items = loads ? [] : stockService.stock(CatalogSource.gutenberg.rawValue)
            .map { CatalogShelfEntries.gutenbergMusic(GutenbergMusic.all($0, classical: classical)) } ?? []
        Group {
            if loads {
                // A stock that still loads is no empty page.
                ShelfPlaceholderRow(title: "Project Gutenberg")
            } else if items.isEmpty {
                EmptyStateView(title: Text(verbatim: "Project Gutenberg"), systemImage: "music.note")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        Text(GutenbergMusic.rightsNotice)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal)
                            .foldLeadingHalf()
                        CoverGrid(columns: columns) {
                            ForEach(items) { item in
                                GutenbergMusicTile(item: item, playerCoordinator: playerCoordinator)
                            }
                        }
                        .padding(.horizontal)
                    }
                    .padding(.top, TabContentLayout.topInset)
                    .bottomBarClearance()
                }
            }
        }
        .navigationTitle(Text(verbatim: "Project Gutenberg"))
    }
}

/// One Gutenberg music work as a tile: a tap opens it, its menu is the one
/// of the catalogue's music tiles (details, Up Next). No download entry of
/// music: a Gutenberg title stays a book by its kind.
struct GutenbergMusicTile: View {
    @Environment(\.pushMusicRoute) private var pushRoute
    let item: LibraryItem
    @ObservedObject var playerCoordinator: PlayerCoordinator

    var body: some View {
        FreeCatalogBookTile(item: item, placeholderSystemImage: "music.note") {
            Task {
                await CatalogTap.open(item: item, coordinator: playerCoordinator,
                                      pushMusicRoute: { pushRoute($0) })
            }
        }
        .contextMenu {
            CatalogDetailsButton(itemId: item.id)
            CatalogQueueButtons(itemId: item.id)
        }
    }
}
