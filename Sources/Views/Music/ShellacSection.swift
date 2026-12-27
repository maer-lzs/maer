// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import OSLog

/// THE "Old Records" row, rendered by the music tab AND by "Discover ·
/// Music". One view for both, so the two cannot drift apart.
///
/// It is an ordinary catalogue tile row, built like the netlabels and
/// Jamendo rows: a heading with a chevron, tiles below it. The nine shelves
/// live on the surface behind the chevron, which shows them below its own
/// popular row.
///
/// The content is the PARENT query of the shelves, so the row and the
/// shelves draw from one basis instead of two.
struct ShellacSection: View {
    @ObservedObject var playerCoordinator: PlayerCoordinator
    @Environment(\.pushMusicRoute) private var pushRoute

    @State private var titles: [LibraryItem] = []
    @State private var isLoading = false
    @State var failed = false
    /// Who answers for the row, from the stored day or the source; a
    /// witness hands in its own.
    var popular: Popular = ShellacSection.ofTheDay

    typealias Popular = (ArchiveMusicArea, CatalogPage) async throws -> [ArchivePopularDoc]
    static let ofTheDay: Popular = { area, page in
        try await CatalogShelfSource.areaPopular(
            area: area, rows: 12, page: page, slot: ShellacSection.rowSlot,
            storedDay: CatalogShelfSource.storedDay(surface: area.key))
    }

    private var area: ArchiveMusicArea { ArchiveMusicCatalog.shellacAll }

    /// The row reaches into a DIFFERENT place of the same stock than the
    /// popular row on the surface behind the chevron. Both rotate daily; with
    /// the same seed they would begin with the same tiles, and the chevron
    /// would lead to what the user is already looking at.
    static let rowSalt = CatalogRotation.salt(forShelf: "shellac-all-row")

    /// The store slot of this row. The area page files its own row under the
    /// area key too, and two rows of the same area on different pages must
    /// not overwrite each other's day.
    static let rowSlot = "popular-row"

    var body: some View {
        SwitchableTileRow(
            // A failure stands in the content, which can ask again.
            state: isLoading && titles.isEmpty ? .loading
                : (titles.isEmpty && !failed ? .empty : .ready),
            emptyText: "Nothing in this shelf right now."
        ) {
            heading
        } content: {
            rowContent
        }
        .task { await load() }
    }

    /// Onto the surface with the shelves.
    var heading: RowHeading<MusicRoute> {
        RowHeading.entry("Old Records", destination: MusicRoute.shellacArea)
            .catalogShuffle(area: area, coordinator: playerCoordinator)
    }

    @ViewBuilder
    var rowContent: some View {
        if failed {
            LoadFailedView(form: .row, sentence: "This shelf could not be loaded. Check your connection.") {
                Task { await load() }
            }
            .padding(.horizontal)
        } else {
            tileRow
        }
    }

    private var tileRow: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(RowPreview.cut(titles)) { item in
                    FreeCatalogBookTile(
                        item: item,
                        placeholderSystemImage: "music.note",
                        onTap: {
                            Task {
                                await CatalogTap.open(item: item, coordinator: playerCoordinator,
                                                      pushMusicRoute: { pushRoute($0) })
                            }
                        })
                    .cardRowSlot(spacing: 14)
                    .contextMenu {
                        Button {
                            Task { await playerCoordinator.open(item: item) }
                        } label: { Label("Play", systemImage: "play.fill") }
                        CatalogQueueButtons(itemId: item.id)
                        MusicDownloadMenuItems(itemId: item.id)
                    }
                }
            }
            .padding(.horizontal)
        }
        .rowReachesUnderSideColumn()
    }

    private func load() async {
        guard titles.isEmpty else { return }
        isLoading = true
        failed = false
        defer { isLoading = false }
        let answer = await Self.rowTitles(popular: popular)
        if let loaded = answer.value { titles = loaded }
        failed = answer.failed
    }

    /// The row's titles, also the old-records lane of the music tab's
    /// Browse row; an answer without a title is no failure (logged).
    /// `popular` asks the source; a witness hands in its own.
    static func rowTitles(popular: Popular = ShellacSection.ofTheDay) async -> FetchAnswer<[LibraryItem]> {
        let area = ArchiveMusicCatalog.shellacAll
        // Same daily rotation as the other popularity rows: the all-time
        // ranking would otherwise never change.
        let page = CatalogPage.rotating(.init(fixedTotal: area.measuredTotal, day: Date(), salt: rowSalt))
        do {
            let docs = try await popular(area, page)
            // A shown preview goes through the ONE probed entry point, so no
            // withdrawn item shows.
            return .value(await FreeCatalogLoader.picks(docs, cap: RowPreview.limit,
                                                        provider: FreeCatalogProvider.shared))
        } catch {
            if !error.isCancellation {
                Logger.library.error("SHELLAC row \(area.key, privacy: .public) FAILED: \(FailureReason.of(error), privacy: .public)")
            }
            return .from(error)
        }
    }
}
