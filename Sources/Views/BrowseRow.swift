// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

/// One tile of the Browse row: a recommended show, a free-music title,
/// or a tile of the catalog mix (a radio-play feed or a catalog title).
enum BrowseTile: Identifiable {
    case recommendation(PodcastSearchResult)
    case music(LibraryItem)
    case catalog(CatalogMix.Tile)

    var id: String {
        switch self {
        case .recommendation(let result): "rec:\(result.feedURL)"
        case .music(let item): "music:\(item.id)"
        case .catalog(let tile): "cat:\(tile.id)"
        }
    }

    /// The kind the tile shows as, the one its mark would name.
    var kind: MediaType? {
        switch self {
        case .recommendation: .podcasts
        case .music: .music
        case .catalog(.feed): .podcasts
        case .catalog(.item(let item)):
            MediaFamily.kind(for: item.id, markedForm: ListeningStore.startedForm(item.id))
        }
    }
}

/// The Browse page of one area, pushed from a tab's Browse row. Registered
/// on every tab stack (`LibraryView.librarySurface`).
nonisolated struct BrowseRoute: Hashable {
    let area: BrowseSection.Group
}

/// The Browse row: on Start the recommendations, the free music and the
/// free audiobooks and radio plays, in a media tab the lanes of its area
/// (`TabBrowse`), as ONE double row mixed rank by rank (`BrowseMix`). Two
/// tiles per column, scrolled sideways. Every tile keeps its own tap (a
/// show its preview, a catalog title its page, a music title its album
/// page) and carries its kind where the row mixes kinds. The chevron
/// opens the Browse page, on Start with every source, in a tab with the
/// tab's area.
struct BrowseRow: View {
    let tiles: [BrowseTile]
    /// The recommendation's reason line, the one the row always had.
    let reason: (PodcastSearchResult) -> String
    @ObservedObject var playerCoordinator: PlayerCoordinator
    /// The tab's area; nil on Start.
    var area: BrowseSection.Group? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let area {
                RowHeading.entry("Browse", destination: BrowseRoute(area: area))
                    .accessibilityIdentifier("browse-\(area.rawValue)")
            } else {
                RowHeading.entry("Browse", destination: MixedRowRoute.browse)
                    .accessibilityIdentifier("home-browse")
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(BrowseMix.columns(tiles), id: \.first?.id) { column in
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(column) { tile in
                                BrowseTileView(tile: tile, marksKinds: marksKinds, reason: reason,
                                               playerCoordinator: playerCoordinator)
                            }
                        }
                        .cardRowSlot()
                    }
                }
                .padding(.horizontal)
            }
            .rowReachesUnderSideColumn()
        }
    }

    /// Marks only where the row mixes kinds (`BrowseMix.marksKinds`).
    private var marksKinds: Bool {
        BrowseMix.marksKinds(tiles.map(\.kind))
    }
}

/// One Browse tile in its own form: a show its preview, a catalog title
/// its page, a music title its album page (`CatalogDetailsPage`), on the
/// stack of the tab it stands in. Drawn by the Browse row.
struct BrowseTileView: View {
    let tile: BrowseTile
    /// Whether the tile carries its kind; only a row that mixes kinds asks.
    let marksKinds: Bool
    let reason: (PodcastSearchResult) -> String
    @ObservedObject var playerCoordinator: PlayerCoordinator
    @Environment(\.pushMusicRoute) private var pushMusicRoute
    @Environment(\.pushFreeAudiobooksRoute) private var pushFreeAudiobooksRoute

    var body: some View {
        switch tile {
        case .recommendation(let result):
            RecommendationTile(result: result, subtitle: reason(result))
                .stackedKind(marksKinds ? .podcasts : nil)
                .recommendationHideMenu(result)
        case .music(let item):
            FreeCatalogBookTile(
                item: item,
                // A work not started yet has no form; this share is music.
                placeholderSystemImage: MediaFamily.placeholderSymbol(
                    for: item.id, markedForm: ListeningStore.startedForm(item.id) ?? .album),
                onTap: {
                    CatalogDetailsPage.open(itemId: item.id, unstartedForm: .album,
                                            pushMusicRoute: pushMusicRoute.run,
                                            pushFreeAudiobooksRoute: pushFreeAudiobooksRoute.run)
                })
                .stackedKind(marksKinds ? .music : nil)
                .contextMenu {
                    CollectionMenuItems.catalog(item, playerCoordinator: playerCoordinator)
                }
        case .catalog(let tile):
            CatalogMixTile(tile: tile, marksKind: marksKinds, playerCoordinator: playerCoordinator)
        }
    }
}

/// The heading over the Browse sections a tab without stock of its own
/// carries (`TabBrowse.Form.sections`). It heads a group of rows, not a
/// row, and says Browse as the row says it in every other form.
struct OpenCatalogsHeading: View {
    var body: some View {
        Text("Browse")
            .font(.title2.bold())
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal)
    }
}

/// The Browse page behind the row: every foreign catalog and directory as
/// a tile, or the tiles of one area behind a tab's row. Each area is its
/// title over one row with a tile per source (`BrowseSourceTile`): the
/// mosaic of the lists from the first covers of the source, read from the
/// same stores the rows read, its name below, a tap onto its existing
/// page. Which sections stand is `BrowseSection.shown`, the question the
/// pages ask. In a wide window the areas stand in two columns divided at
/// the fold (`FoldColumns`, `BrowseSection.columns`), nothing over it.
struct BrowsePage: View {
    /// Handed in by the host, which observes the store already.
    @ObservedObject var freeCatalogStore: FreeCatalogStore
    @ObservedObject var playerCoordinator: PlayerCoordinator
    /// The tab's area; nil shows every area (Start).
    var area: BrowseSection.Group? = nil
    @ObservedObject private var recommendations = PodcastRecommendationsStore.shared
    /// The kept stocks: the Gutenberg lane comes once its stock is held.
    @ObservedObject private var stockService = CatalogStockService.shared
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// Where a title's cover is, as its tile asks.
    @Environment(\.itemRouter) private var router
    /// The old-records lane, from the row's own query (`ShellacSection.rowTitles`).
    @State private var oldRecords: [LibraryItem] = []
    /// The charts lane: the first genre of the charts page.
    @State private var charts: [PodcastSearchResult] = []

    private var sections: [BrowseSection] {
        BrowseSection.shown(in: area, isAllowed: Self.isAllowed)
    }

    /// Whether a source of a section may be asked. PodcastIndex counts
    /// only with a key, as everywhere.
    static func isAllowed(_ key: String) -> Bool {
        key == "podcastIndex"
            ? AppStorageKeys.podcastIndexActive
            : ExternalSources.source(key: key).map { ExternalSources.isAllowed($0) } ?? false
    }

    /// A tab's Browse row: one lane per section of its area that the page
    /// shows, in the page's order, mixed rank by rank. A lane whose row
    /// switch is off is handed in empty.
    static func rowTiles(in area: BrowseSection.Group,
                         lane: (BrowseSection) -> [BrowseTile]) -> [BrowseTile] {
        BrowseMix.interleave(BrowseSection.shown(in: area, isAllowed: isAllowed).map(lane),
                             limit: RowPreview.limit * 2)
    }

    var body: some View {
        GeometryReader { geo in
            if BookDetailLayout.of(width: geo.size.width, height: geo.size.height,
                                   compactHeight: verticalSizeClass == .compact) == .twoColumns {
                let halves = BrowseSection.columns(sections)
                FoldColumns { _ in
                    // The leading column ends before the fold: its rows do
                    // not reach past it toward the side column.
                    lanes(halves.leading)
                        .environment(\.sideColumnReach, 0)
                } trailing: { _ in
                    lanes(halves.trailing,
                          continued: BrowseSection.continuedGroups(leading: halves.leading, trailing: halves.trailing))
                }
            } else {
                lanes(sections)
            }
        }
        .navigationTitle(Text("Browse"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: sections) { await load() }
    }

    /// The areas of some sections, each its title over one row with a tile
    /// per source, in one scroll. An area `continued` from the leading
    /// column keeps its title's room here but not the title
    /// (`BrowseSection.continuedGroups`).
    private func lanes(_ shown: [BrowseSection], continued: Set<BrowseSection.Group> = []) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: TabContentLayout.sectionSpacing) {
                ForEach(BrowseSection.Group.allCases) { group in
                    let inGroup = shown.filter { $0.group == group }
                    if !inGroup.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(Self.title(group))
                                .font(.headline).foregroundStyle(.secondary)
                                .padding(.horizontal)
                                .opacity(continued.contains(group) ? 0 : 1)
                                .accessibilityHidden(continued.contains(group))
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: 12) {
                                    ForEach(inGroup) { section in
                                        entry(section)
                                            .cardRowSlot()
                                    }
                                }
                                .padding(.horizontal)
                            }
                            .rowReachesUnderSideColumn()
                        }
                    }
                }
            }
            .padding(.top, TabContentLayout.topInset)
            .bottomBarClearance()
        }
        .reportsBottomBarScroll()
    }

    /// A lane's tiles, from the stores the tabs' rows read. An area whose
    /// switch is off asks nothing and its lane keeps the heading alone.
    private func tiles(_ section: BrowseSection) -> [BrowseTile] {
        let languages = SuggestionLanguages.current()
        switch section {
        case .recommendations:
            return PodcastShowSources.excludingOwned(recommendations.results).map(BrowseTile.recommendation)
        case .charts:
            return charts.map(BrowseTile.recommendation)
        case .classical:
            return AppStorageKeys.freeClassicalActive ? freeCatalogStore.rows.classical.map(BrowseTile.music) : []
        case .netlabels:
            return AppStorageKeys.netlabelsActive ? freeCatalogStore.rows.netlabels.map(BrowseTile.music) : []
        case .oldRecords:
            return AppStorageKeys.shellacActive ? oldRecords.map(BrowseTile.music) : []
        case .jamendo:
            return AppStorageKeys.jamendoActive ? freeCatalogStore.rows.freeMusic.map(BrowseTile.music) : []
        case .librivox:
            return freeCatalogStore.sourceRows.librivoxPopular.map { .catalog(.item($0)) }
        case .gutenberg:
            return freeCatalogStore.sourceRows.gutenberg.map { .catalog(.item($0)) }
        case .archiveBooks:
            return freeCatalogStore.sourceRows.archiveBooks.map { .catalog(.item($0)) }
        case .oldTimeRadio:
            return freeCatalogStore.sourceRows.oldTimeRadio.map { .catalog(.item($0)) }
        case .publicFeeds:
            return OERRLiveStore.feeds(for: .oerr, languages: languages).map { .catalog(.feed($0)) }
        case .independentFeeds:
            return OERRLiveStore.feeds(for: .independents, languages: languages).map { .catalog(.feed($0)) }
        case .musopen:
            return AppStorageKeys.musopenActive ? freeCatalogStore.rows.musopen.map(BrowseTile.music) : []
        case .gutenbergMusic:
            return CatalogShelfEntries.gutenbergMusicFill(classical: false, stocks: stockService).items.map(BrowseTile.music)
        }
    }

    /// Why a lane stands empty, where its store says so. Start drops the
    /// free music silently (with a log line); the page says why.
    private func problem(_ section: BrowseSection) -> String? {
        if section == .jamendo && AppStorageKeys.jamendoActive { return freeCatalogStore.rows.freeMusicProblem }
        if section == .musopen && AppStorageKeys.musopenActive { return freeCatalogStore.rows.problems[.musopen] }
        return nil
    }

    /// What the stores do not hold yet: the catalogs' sources, the
    /// recommendations, the old records and the charts' first genre, each
    /// only while its section stands. They load side by side
    /// (`BrowseLoad.together`); each lane fills when its own answer comes.
    private func load() async {
        #if DEBUG
        if UITestSeed.isActive { return }
        #endif
        var steps: [BrowseLoad.Step] = []
        if sections.contains(where: { $0.group == .books }) {
            steps.append { await freeCatalogStore.ensureSourcesLoaded() }
        }
        if sections.contains(.recommendations) {
            steps.append { await recommendations.refreshIfNeeded() }
        }
        if sections.contains(.oldRecords), AppStorageKeys.shellacActive, oldRecords.isEmpty {
            steps.append {
                if let titles = await ShellacSection.rowTitles() { oldRecords = titles }
            }
        }
        if sections.contains(.charts), charts.isEmpty, let chip = CatalogGenreAxis.hoerspielChips.first {
            steps.append {
                if let pool = await CatalogGenreAxis.chartPool(for: chip).value { charts = pool }
            }
        }
        await BrowseLoad.together(steps)
    }

    private static func title(_ group: BrowseSection.Group) -> LocalizedStringKey {
        switch group {
        case .podcasts: "Podcasts"
        case .music: "Music"
        case .books: "Audiobooks and Radio Plays"
        }
    }

    /// A source's tile leads to the surface its covers come from.
    @ViewBuilder
    private func entry(_ section: BrowseSection) -> some View {
        switch section {
        case .recommendations:
            source(section, Text("Recommended"), destination: PodcastRoute.recommendations)
        case .charts:
            source(section, Text("Popular Radio-Play Podcasts"), destination: PodcastRoute.charts)
        case .classical:
            source(section, Text("Classical"), destination: MusicRoute.archiveMusic(ArchiveMusicCatalog.classical))
        case .netlabels:
            source(section, Text("Netlabels"), destination: MusicRoute.archiveMusic(ArchiveMusicCatalog.netlabels))
        case .oldRecords:
            source(section, Text("Old Records"), destination: MusicRoute.shellacArea)
        case .jamendo:
            source(section, Text("Music (Jamendo)"), destination: MusicRoute.freeJamendo)
        case .librivox:
            source(section, Text(verbatim: CatalogSource.librivox.title), destination: FreeAudiobooksRoute.source(.librivox))
        case .gutenberg:
            source(section, Text(verbatim: CatalogSource.gutenberg.title), destination: FreeAudiobooksRoute.source(.gutenberg))
        case .archiveBooks:
            source(section, Text(verbatim: CatalogSource.archiveBooks.title), destination: FreeAudiobooksRoute.source(.archiveBooks))
        case .oldTimeRadio:
            source(section, Text(verbatim: CatalogSource.oldTimeRadio.title), destination: FreeAudiobooksRoute.source(.oldTimeRadio))
        case .publicFeeds:
            source(section, Text(verbatim: CatalogSource.oerr.title), destination: FreeAudiobooksRoute.oerrCountries)
        case .independentFeeds:
            source(section, Text(verbatim: CatalogSource.independents.title), destination: FreeAudiobooksRoute.source(.independents))
        case .musopen:
            source(section, Text(verbatim: "Musopen"), destination: MusicRoute.musopen)
        case .gutenbergMusic:
            source(section, Text(verbatim: "Project Gutenberg"), destination: MusicRoute.gutenbergMusic(classical: false))
        }
    }

    /// The tile of one source: the first covers of its tiles, its name and,
    /// while it has none, why it stands empty, onto `destination`.
    private func source<Destination: Hashable>(_ section: BrowseSection, _ name: Text,
                                               destination: Destination) -> some View {
        let shown = tiles(section)
        return BrowseSourceTile(name: name, glyphGroup: section.group, mosaicID: section.rawValue,
                                candidates: shown.prefix(RowPreview.limit).map { $0.coverCandidate(router.coverURL) },
                                problem: shown.isEmpty ? problem(section) : nil, destination: destination)
            .accessibilityIdentifier("browse-source-\(section.rawValue)")
    }
}

extension BrowseTile {
    /// Where the tile's cover comes from, as the tile itself draws it.
    func coverCandidate(_ coverURL: @MainActor (String) -> URL?) -> BrowseSourceCovers.Candidate {
        switch self {
        case .recommendation(let result):
            result.coverCandidate
        case .catalog(.feed(let entry)):
            // A curated feed becomes a show in one place, as on its tile.
            PodcastSearchResult(curated: entry).coverCandidate
        case .music(let item), .catalog(.item(let item)):
            .cover(coverURL(item.id))
        }
    }
}

extension PodcastSearchResult {
    /// The show's cover as its tile draws it (`RecommendationTile`).
    var coverCandidate: BrowseSourceCovers.Candidate {
        BrowseSourceCovers.candidate(artworkURL: artworkURL, feedURL: feedURL)
    }
}

/// One source on the Browse page: the mosaic of the lists from the first
/// covers of its content, its name below, a tap onto its page. Feeds
/// without their own image take the image fetched from the feed, each
/// asked once (`BrowseSourceCovers`).
struct BrowseSourceTile<Destination: Hashable>: View {
    let name: Text
    let glyphGroup: BrowseSection.Group
    /// Keys the mosaic's tint, stable per source.
    let mosaicID: String
    let candidates: [BrowseSourceCovers.Candidate]
    var problem: String?
    let destination: Destination
    /// The feeds asked so far; nil for one that answered without an image.
    @State private var fetched: [String: URL?] = [:]

    var body: some View {
        NavigationLink(value: destination) {
            VStack(alignment: .leading, spacing: 6) {
                PlaylistArtwork(playlistID: mosaicID,
                                coverURLs: BrowseSourceCovers.covers(candidates, fetched: fetched),
                                glyph: BrowseSourceCovers.glyph(for: glyphGroup))
                name
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                if let problem {
                    Text(problem)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // Like every card in a row: past the first accessibility size the
        // name breaks inside its words in the slot's width.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .combine)
        .task(id: BrowseSourceCovers.feedsToFetch(candidates, fetched: fetched)) {
            let asked = BrowseSourceCovers.feedsToFetch(candidates, fetched: fetched)
            guard !asked.isEmpty else { return }
            // The tile stays a moment before a feed is asked (`TileDwell`);
            // the answers land together, so the next round asks only what
            // is still missing.
            let answers = await TileDwell.standing {
                await withTaskGroup(of: (String, URL?).self) { group in
                    for feed in asked {
                        group.addTask { (feed, await FeedArtwork.channelImage(feedURL: feed)) }
                    }
                    var answers: [(String, URL?)] = []
                    for await answer in group { answers.append(answer) }
                    return answers
                }
            }
            guard !Task.isCancelled else { return }
            for (feed, url) in answers {
                // updateValue keeps a feed without an image as known.
                fetched.updateValue(url, forKey: feed)
            }
        }
    }
}

/// The Browse page's loads side by side: every step starts at once, and
/// the whole lasts as long as the slowest, not as long as all of them.
/// Each step publishes its own lane; none waits for another.
enum BrowseLoad {
    typealias Step = @MainActor @Sendable () async -> Void

    static func together(_ steps: [Step]) async {
        await withTaskGroup(of: Void.self) { group in
            for step in steps {
                group.addTask { await step() }
            }
        }
    }
}

