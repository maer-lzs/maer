// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import OSLog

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
    var marksKinds: Bool {
        BrowseMix.marksKinds(tiles.map(\.kind))
    }
}

/// Start's Browse: the one row of the mixed shares, none without tiles,
/// and a log line for each share that is on but stands empty.
struct StartBrowse: View {
    let tiles: [BrowseTile]
    let dropReasons: [String]
    let reason: (PodcastSearchResult) -> String
    @ObservedObject var playerCoordinator: PlayerCoordinator

    var body: some View {
        Group {
            if !tiles.isEmpty {
                BrowseRow(tiles: tiles,
                          reason: reason,
                          playerCoordinator: playerCoordinator)
            }
        }
        .task(id: dropReasons) {
            for reason in dropReasons {
                Logger.library.notice("BROWSE share dropped \(reason, privacy: .public)")
            }
        }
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
                placeholderSystemImage: BrowseMix.musicPlaceholder(for: item.id, started: ListeningStore.startedForm(item.id)),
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
    @ObservedObject var stockService = CatalogStockService.shared
    /// Where a title's cover is, as its tile asks.
    @Environment(\.itemRouter) private var router
    /// The old-records lane, from the row's own query (`ShellacSection.rowTitles`).
    @State var oldRecords: [LibraryItem] = []
    /// The charts lane: the first genre of the charts page.
    @State var charts: [PodcastSearchResult] = []

    var sections: [BrowseSection] {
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
        BrowseColumns(sections: sections) { entry($0) }
            .navigationTitle(Text("Browse"))
            .navigationBarTitleDisplayMode(.inline)
            .task(id: sections) { await load() }
    }

    /// A lane's tiles, from the stores the tabs' rows read. An area whose
    /// switch is off asks nothing and its lane keeps the heading alone.
    func tiles(_ section: BrowseSection) -> [BrowseTile] {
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

    /// The lanes this page asks itself whose last answer was a failure.
    @State var failedLanes: Set<BrowseLoad.Lane> = []

    /// Why a lane stands empty, as its load said. Start drops an empty share
    /// silently (with a log line); the page says why, and the tile leads to
    /// the source's page with its retry. No section without a word: a new
    /// one does not compile before it names where its failure stands.
    func problem(_ section: BrowseSection) -> String? {
        let rows = freeCatalogStore.rows
        func unread(_ failed: Bool) -> String? { failed ? String(localized: "This catalog could not be loaded.") : nil }
        func source(_ source: CatalogSource) -> String? { unread(freeCatalogStore.sourcesFailures[source] != nil) }
        switch section {
        case .jamendo: return AppStorageKeys.jamendoActive ? rows.freeMusicProblem : nil
        case .musopen: return AppStorageKeys.musopenActive ? rows.problems[.musopen] : nil
        case .classical: return AppStorageKeys.freeClassicalActive ? rows.problems[.classical] : nil
        case .netlabels: return AppStorageKeys.netlabelsActive ? rows.problems[.netlabels] : nil
        case .oldRecords: return unread(AppStorageKeys.shellacActive && failedLanes.contains(.oldRecords))
        case .charts: return unread(failedLanes.contains(.charts))
        case .librivox: return source(.librivox)
        case .gutenberg: return source(.gutenberg)
        case .archiveBooks: return source(.archiveBooks)
        case .oldTimeRadio: return source(.oldTimeRadio)
        // The curated feeds need no answer; the recommendations and the
        // stock of the Gutenberg music keep no failure to say.
        case .publicFeeds, .independentFeeds, .recommendations, .gutenbergMusic: return nil
        }
    }

    /// What the stores do not hold yet: the catalogs' sources, the
    /// recommendations, the old records and the charts' first genre, each
    /// only while its section stands. They load side by side
    /// (`BrowseLoad.together`); each lane fills when its own answer comes.
    private func load() async {
        #if DEBUG
        if UITestSeed.isActive { return }
        #endif
        await BrowseLoad.together(wanted.map(step))
    }

    /// The loads this page starts now.
    var wanted: [BrowseLoad.Lane] {
        BrowseLoad.wanted(sections, oldRecordsActive: AppStorageKeys.shellacActive, holdsOldRecords: !oldRecords.isEmpty,
                          holdsCharts: !charts.isEmpty, hasChartGenre: CatalogGenreAxis.hoerspielChips.first != nil)
    }

    private func step(_ lane: BrowseLoad.Lane) -> BrowseLoad.Step {
        switch lane {
        case .sources:
            return { await freeCatalogStore.ensureSourcesLoaded() }
        case .recommendations:
            return { await recommendations.refreshIfNeeded() }
        case .oldRecords:
            return {
                let answer = await ShellacSection.rowTitles()
                if let titles = answer.value { oldRecords = titles }
                note(.oldRecords, failed: answer.failed)
            }
        case .charts:
            return {
                guard let chip = CatalogGenreAxis.hoerspielChips.first else { return }
                let answer = await CatalogGenreAxis.chartPool(for: chip)
                if let pool = answer.value { charts = pool }
                note(.charts, failed: answer.failed)
            }
        }
    }

    private func note(_ lane: BrowseLoad.Lane, failed: Bool) {
        if failed { failedLanes.insert(lane) } else { failedLanes.remove(lane) }
    }

    /// A source's tile leads to the surface its covers come from
    /// (`BrowseDestination`).
    @ViewBuilder
    func entry(_ section: BrowseSection) -> some View {
        switch BrowseDestination.of(section) {
        case .podcasts(let route): source(section, Self.name(section), destination: route)
        case .music(let route): source(section, Self.name(section), destination: route)
        case .books(let route): source(section, Self.name(section), destination: route)
        }
    }

    private static func name(_ section: BrowseSection) -> Text {
        switch section {
        case .recommendations: Text("Recommended")
        case .charts: Text("Popular Radio-Play Podcasts")
        case .classical: Text("Classical")
        case .netlabels: Text("Netlabels")
        case .oldRecords: Text("Old Records")
        case .jamendo: Text("Music (Jamendo)")
        case .librivox: Text(verbatim: CatalogSource.librivox.title)
        case .gutenberg: Text(verbatim: CatalogSource.gutenberg.title)
        case .archiveBooks: Text(verbatim: CatalogSource.archiveBooks.title)
        case .oldTimeRadio: Text(verbatim: CatalogSource.oldTimeRadio.title)
        case .publicFeeds: Text(verbatim: CatalogSource.oerr.title)
        case .independentFeeds: Text(verbatim: CatalogSource.independents.title)
        case .musopen: Text(verbatim: "Musopen")
        case .gutenbergMusic: Text(verbatim: "Project Gutenberg")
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

/// The areas of the Browse page, one scroll in a narrow window and two
/// columns divided at the fold in a wide one. `entry` draws a source.
struct BrowseColumns<Entry: View>: View {
    let sections: [BrowseSection]
    @ViewBuilder var entry: (BrowseSection) -> Entry
    @Environment(\.verticalSizeClass) private var verticalSizeClass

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

    private static func title(_ group: BrowseSection.Group) -> LocalizedStringKey {
        switch group {
        case .podcasts: "Podcasts"
        case .music: "Music"
        case .books: "Audiobooks and Radio Plays"
        }
    }
}

/// The surface a source's tile on the Browse page opens: the one its
/// covers come from, as the route of the stack it belongs to.
enum BrowseDestination: Hashable {
    case podcasts(PodcastRoute)
    case music(MusicRoute)
    case books(FreeAudiobooksRoute)

    static func of(_ section: BrowseSection) -> BrowseDestination {
        switch section {
        case .recommendations: .podcasts(.recommendations)
        case .charts: .podcasts(.charts)
        case .classical: .music(.archiveMusic(ArchiveMusicCatalog.classical))
        case .netlabels: .music(.archiveMusic(ArchiveMusicCatalog.netlabels))
        case .oldRecords: .music(.shellacArea)
        case .jamendo: .music(.freeJamendo)
        case .musopen: .music(.musopen)
        case .gutenbergMusic: .music(.gutenbergMusic(classical: false))
        case .librivox: .books(.source(.librivox))
        case .gutenberg: .books(.source(.gutenberg))
        case .archiveBooks: .books(.source(.archiveBooks))
        case .oldTimeRadio: .books(.source(.oldTimeRadio))
        case .publicFeeds: .books(.oerrCountries)
        case .independentFeeds: .books(.source(.independents))
        }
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
    /// Asks a feed for its image: the one lookup of every tile that shows it.
    var imageOf: @Sendable (String) async -> URL? = { await FeedArtwork.channelImage(feedURL: $0) }
    /// The feeds asked so far; nil for one that answered without an image.
    @State private var fetched: [String: URL?] = [:]

    /// The mosaic, under it the name and the reason it stands empty.
    var card: some View {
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

    var body: some View {
        NavigationLink(value: destination) { card }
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
            let imageOf = imageOf
            let answers = await TileDwell.standing {
                await withTaskGroup(of: (String, URL?).self) { group in
                    for feed in asked {
                        group.addTask { (feed, await imageOf(feed)) }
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

    /// What the page may have to load.
    nonisolated enum Lane: Equatable, Sendable {
        case sources, recommendations, oldRecords, charts
    }

    /// The loads of a page with these sections, each only while its section
    /// stands and the page does not hold its answer yet.
    nonisolated static func wanted(_ sections: [BrowseSection], oldRecordsActive: Bool, holdsOldRecords: Bool,
                                   holdsCharts: Bool, hasChartGenre: Bool) -> [Lane] {
        var lanes: [Lane] = []
        if sections.contains(where: { $0.group == .books }) { lanes.append(.sources) }
        if sections.contains(.recommendations) { lanes.append(.recommendations) }
        if sections.contains(.oldRecords), oldRecordsActive, !holdsOldRecords { lanes.append(.oldRecords) }
        if sections.contains(.charts), !holdsCharts, hasChartGenre { lanes.append(.charts) }
        return lanes
    }

    static func together(_ steps: [Step]) async {
        await withTaskGroup(of: Void.self) { group in
            for step in steps {
                group.addTask { await step() }
            }
        }
    }
}

