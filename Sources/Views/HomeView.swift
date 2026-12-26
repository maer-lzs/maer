// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import Combine
import OSLog

/// Home = cross-section aggregation tab. It is NOT a library. The media tabs
/// stay full libraries. Reuses ONLY existing components (PlayQueueRow,
/// AlbumCell) and ranks STRICTLY by timestamp via HomeSections. Sections are
/// computed from a snapshot in a `.task` (staged),
/// never in the body.
struct HomeView: View {
    @Environment(\.itemRouter) private var router
    @ObservedObject var playerCoordinator: PlayerCoordinator
    var isActive: Bool = true
    @ObservedObject var libraryViewModel: LibraryViewModel
    /// The settings Start reads, handed in by its shell (`HomeTab`), which
    /// holds them as `@AppStorage`.
    var settings = HomeTabSettings()
    @ObservedObject private var queue = PlayQueue.shared
    /// Start in colour, for the view of the type colours (`ColourPreview`).
    private var colourfulStart: Bool { settings.colourfulStart }

    /// Recency-ordered ids of in-progress books + episodes. Resolved to the
    /// matching FeaturedCard (book vs podcast) in the view. The same cards
    /// as the library tabs, no Home-specific component.
    @State private var continueIds: [String] = []
    /// The row is a preview. Its PAGE needs the uncapped stock. Kept
    /// beside the row's list (not derived from it) because the row's own
    /// limit is a curation, which a full list must not inherit.
    @State private var continueIdsAll: [String] = []
    @State private var recentlyAddedAll: [LibraryItem] = []
    /// Progress per started album or playlist (id → progress); "Listen
    /// Again" ranks music by its moment. Store-backed (LateMusicValues): a late result publishes here instead
    /// of expiring; the view only reads.
    private var musicContinueProgress: [String: BookProgress] { lateMusic.progress }
    /// "Latest Episodes": newest episode of each recently-active show, shown
    /// as episode tiles in a 2-row adaptive grid.
    @State private var recentEpisodeItems: [LibraryItem] = []
    /// The co-listened shows of the last computation, for the grid's tiles.
    @State private var recentEpisodeCoListened: [CoListened.Show] = []
    /// Radio on Home: recently played stations (RadioStore recents, loaded in
    /// the same compute pass as the other sections. No extra observer).
    @State private var radioRecents: [RadioStation] = []
    /// Counts the changes of the stations: one heard again keeps the ring as
    /// it is and moves only its moment.
    @State private var stationsRound = 0
    /// "Listen Again" as last read (`readListenAgain`): the preview and
    /// how many the sources carry.
    @State private var listenAgainShown: [RecentlyPlayedRow.Entry] = []
    @State private var listenAgainCount = 0
    /// "Rediscover": daily-rotated local picks (paused / unheard / next
    /// volume). Empty hides the section.
    @State private var rediscoverPicks: [RediscoverSections.Pick] = []
    /// The full pool behind the daily row (page + counted chevron).
    @State private var rediscoverPool = RediscoverSections.Pool()
    /// The opt-out of Recommended (the foreign suggestions). Rediscover,
    /// which shows only the person's own books, has its own switch.
    private var recommendationsEnabled: Bool { settings.recommendationsEnabled }
    @ObservedObject private var recommendations = PodcastRecommendationsStore.shared
    @ObservedObject private var subs = PodcastSubscriptions.shared
    /// The one seam every listening row hangs on (see `ListeningRevision`).
    @ObservedObject private var revision = ListeningRevision.shared
    // The Home page does not observe DownloadManager/NetworkMonitor: a
    // download-progress tick would re-render the whole page and every
    // section, so each tile's availability lives in its own MediaAvailabilityScope.
    @Environment(\.pushPodcastRoute) private var pushRoute
    /// "Recently Added": newly added books + albums, mixed by added time.
    /// Each rendered with its own tab's tile (BookGridCell / AlbumCell).
    @State private var recentlyAddedItems: [LibraryItem] = []
    /// Free-catalog row data. Loaded once per session in
    /// compute() (retry rides the recompute token like everything else).
    /// Shared store. The audiobooks tab row reads the same fill.
    @ObservedObject var freeCatalogStore = FreeCatalogStore.shared
    @Environment(\.isOnline) private var isOnline
    @ObservedObject private var lateMusic = LateMusicValues.shared
    /// Row flips hide the Home surfaces live (loaded rows stay
    /// in the store; the render gate wins). Each row asks ITS switch.
    private var discoverMusicRowVisible: Bool { settings.discoverMusicRowVisible }
    private var discoverBooksRowVisible: Bool { settings.discoverBooksRowVisible }
    private var rediscoverRowVisible: Bool { settings.rediscoverRowVisible }
    private var recentlyAddedRowVisible: Bool { settings.recentlyAddedRowVisible }

    /// Recently PLAYED music albums ("Zuletzt gehört (Musik)"). The
    /// provider's `.recent` shelf; empty (no music server / nothing played)
    /// hides the section.
    private var recentMusicItems: [LibraryItem] { lateMusic.recentAlbums }
    /// The Discover row's subscribed-Set + excluding-subscribed filter,
    /// computed off the body (only when subscriptions/recommendations change)
    /// instead of on every render.
    @State var discoverShown: [PodcastSearchResult] = []
    @State var ready = false
    /// Explicit height for the lazy "Recently Added" cells. The fixed
    /// 150 cover plus a Dynamic-Type-scaling text block, so every cell matches
    /// and none clips. (Device candidate: the text allowance.)
    @ScaledMetric(relativeTo: .caption) private var recentlyAddedTextHeight: CGFloat = 70
    private var recentlyAddedCellHeight: CGFloat { 150 + recentlyAddedTextHeight }

    /// Recompute the Discover row only when its inputs change.
    private var discoverToken: String {
        // The store's CONTENT version instead of the count, as on the podcast
        // tab: a same-size replacement would leave the Discover row stale.
        // The sibling inputs use content identity too, so a swapped
        // subscription at equal count still recomputes (ContentToken).
        //
        // The owned shows as their addresses, neither normalised nor sorted
        // (`HomeDiscoverToken`): `ContentToken` takes no order, and the
        // normalised set was rebuilt over every show at every drawing.
        HomeDiscoverToken.make(recommendationsEnabled: recommendationsEnabled,
                               contentVersion: recommendations.contentVersion,
                               ownedFeeds: PodcastShowSources.ownedShows().map(\.feedURL))
    }

    private func recomputeDiscover() {
        guard recommendationsEnabled else { discoverShown = []; return }
        let fresh = PodcastShowSources.excludingOwned(recommendations.results)
        // Layout-shift: the whole-section insert (2nd from top) routes through
        // the calm gate. Empty→filled IS the shift, so no immediate path here.
        ScrollCalm.run { discoverShown = fresh }
    }

    /// Hiding a MUSIC or EPISODE entry changes none of the counts
    /// below (they are book lists), so the token needs its own signal. Without
    /// it the card stayed on screen until the next unrelated recompute.
    @State private var hiddenRevision = 0
    /// The content and the moment of the last computation, for the gate.
    @State private var lastComputed: (content: String, at: Date)?
    /// Up-Next heading opens the queue sheet (RowHeading.action).
    @State private var showQueueSheet = false

    /// Content identity, never counts (`HomeRecomputeToken`): a subscription
    /// that arrives changes the episode rows, and the listening revision
    /// carries every store event.
    private var recomputeToken: String {
        HomeRecomputeToken.make(
            entryIds: libraryViewModel.entries.map(\.id),
            continueEntries: libraryViewModel.continueListening.map { ($0.id, $0.progress?.lastUpdate ?? 0) },
            recentlyAddedIds: libraryViewModel.recentlyAdded.map(\.id),
            queueIds: queue.shownIds,
            recommendationsEnabled: recommendationsEnabled,
            rediscoverEnabled: rediscoverRowVisible,
            hiddenRevision: hiddenRevision,
            showFeeds: subs.shows.map(\.feedURL),
            revision: revision.value)
    }

    var body: some View {
        ScrollView {
            if ready {
                // The order of the tabs: what you are hearing, what
                // you heard, your stock, and the offer from outside at the
                // bottom. Continue → Routines → Up Next → Listen Again →
                // Latest Episodes → Recently Added → Rediscover → Browse.
                TabSectionStack {
                    continueSection
                    // The lists that pick today's episodes, right after
                    // what is begun and before the plan.
                    routinesSection
                    // The user's own PLAN directly under the continue
                    // cards: own holdings before any shop window, the
                    // same line the whole start surface follows. The
                    // orders are the evening plan, and a plan below the
                    // fold was a plan nobody saw.
                    upNextSection
                    // The HEARING BLOCK. First what has a position, directly
                    // below what you start over.
                    recentlyPlayedSection
                    latestEpisodesSection
                    if recentlyAddedRowVisible { recentlyAddedSection }
                    if rediscoverRowVisible { rediscoverSection }
                    // The offer from outside, ONE double row of three shares
                    // (recommendations, free music, free audiobooks and radio
                    // plays). Free-catalog data loads in compute() (a lazy
                    // below-the-fold view never ran its own task reliably),
                    // the row renders dumb.
                    if browseVisible { browseSection }
                    StartEmptyState(rows: filledRows)
                }
                // Each element in the colour of its medium when Start is
                // in colour (`startElementTint`).
                .environment(\.colourfulStart, ColourPreview.colourfulStart && colourfulStart)
                .onAppear { ColourPreview.takeWidgetHeadingArgument() }
                .padding(.top, TabContentLayout.topInset)
                .bottomBarClearance()
                .transition(.opacity)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 280)
            }
        }
        // Home hangs on the SHARED bottom bar like every tab. Only the visible
        // one reports (active-gate). Transition/feedback edge untouched.
        .reportsBottomBarScroll(active: isActive)
        .onReceive(NotificationCenter.default.publisher(for: .continueHiddenChanged)) { _ in
            hiddenRevision += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .coListenedChanged)) { _ in
            hiddenRevision += 1
        }
        // A finished episode leaves the mounted Continue row WITHOUT a
        // tab switch. The progress store bumps only on deliberate changes
        // (finish, mark, cloud adoption), never per playback tick.
        .onReceive(PodcastProgressStore.shared.objectWillChange
            .receive(on: RunLoop.main)) { _ in
            hiddenRevision += 1
        }
        // A Home row's page. Registered HERE, not on the stack root,
        // because the page needs Home's own state (the music progress map is
        // fetched in compute(). The root has no access to it and re-fetching
        // for a push would hit the network on a tap).
        .navigationDestination(for: MixedRowRoute.self) { route in
            if route == .rediscoverPool {
                // The pool page. Home hands over its computed pool.
                RediscoverPoolPage(pool: rediscoverPool,
                                   playerCoordinator: playerCoordinator,
                                   libraryViewModel: libraryViewModel)
            } else if route == .browse {
                BrowsePage(freeCatalogStore: freeCatalogStore, playerCoordinator: playerCoordinator)
            } else {
                MixedMediaPage(route: route,
                               continueIds: continueIdsAll, addedItems: recentlyAddedAll,
                               playerCoordinator: playerCoordinator,
                               libraryViewModel: libraryViewModel)
            }
        }
        // A switch to Start computes only when the content changed or the
        // last computation is a minute old (`HomeRecomputeGate`); measured
        // on a device, every switch computed, 846 ms each.
        .task(id: HomeRecomputeGate.taskKey(isActive: isActive, content: recomputeToken)) {
            let content = recomputeToken
            guard HomeRecomputeGate.shouldCompute(isActive: isActive, content: content,
                                                  lastComputed: lastComputed, now: Date()) else { return }
            let startedAt = Date()
            await compute()
            if !Task.isCancelled { lastComputed = (content, startedAt) }
        }
        // The catalog loads MISS the first Start pass on a cold start.
        // NetworkMonitor answers false until NWPathMonitor's
        // first update, ensureLoaded()'s guard bailed, and with a cache-fed
        // library the recompute token never changed again (the row appeared
        // only after a tab switch flipped isActive). Same class and same cure
        // as the radio cold start: when connectivity arrives, kick the loads
        // once. The store publishes calm-gated, so the rows appear below the
        // visible area without a jolt.
        // `initial: true` keeps the first pass the subscription used to give:
        // the page must also kick the loads when it appears ALREADY online,
        // not only when the connection arrives later.
        .onChange(of: isOnline, initial: true) { _, connected in
            guard connected, isActive else { return }
            Task {
                // The loaders are REALLY kicked here rather than waited on,
                // and with a budget, so a dead server does not block the
                // return again.
                await SourceBudget.run { await freeCatalogStore.ensureLoaded() }
                await SourceBudget.run { await freeCatalogStore.ensureSourcesLoaded() }
            }
        }
        // Recompute the Discover filter only when its inputs change.
        .task(id: discoverToken) { recomputeDiscover() }
        // Listen Again is read here, not in drawing: a listen, a removed
        // tile, a new album on the shelf, a new station or what continues
        // changes the key; a tab switch does not.
        .task(id: ListenAgainKey.home(albums: recentMusicItems.map(\.id), continued: continueIds,
                                      radio: radioRecents.map(\.id) + [String(stationsRound)], revision: revision.value,
                                      hidden: hiddenRevision)) {
            readListenAgain()
        }
        // A station heard, removed or come from another device.
        .onReceive(NotificationCenter.default.publisher(for: .radioStationsChanged).receive(on: RunLoop.main)) { _ in
            ScrollCalm.run {
                radioRecents = RadioStore.recents()
                stationsRound += 1
            }
        }
        .sheet(isPresented: $showQueueSheet) {
            PlayQueueSheet(playerCoordinator: playerCoordinator)
                .followsAppearanceChoice()
        }
        // A book's page asked from Spotlight stands in front of the queue.
        .onReceive(NotificationCenter.default.publisher(for: BookPageRequest.asked)) { _ in showQueueSheet = false }
    }

    /// What the rows hold, the lists of the device apart: their own section
    /// observes them, and so does `StartEmptyState`.
    private var filledRows: StartRows {
        StartRows(continued: !continueIds.isEmpty, upNext: !queue.isEmpty, listenAgain: !listenAgainShown.isEmpty,
                  episodes: !recentEpisodeItems.isEmpty, added: recentlyAddedRowVisible && !recentlyAddedItems.isEmpty,
                  rediscover: rediscoverRowVisible && !rediscoverPicks.isEmpty, lists: false)
    }

    // MARK: - Sections (reused components only)

    /// "Continue": in-progress books + episodes as the SAME large FeaturedCards
    /// the library tabs use. BookFeaturedCard for books, PodcastFeaturedCard for
    /// episodes. Mixed in one horizontal carousel, ranked by last played. Cards
    /// mean "started"; the rows below (Up Next) mean "planned". No new component.

    @ViewBuilder
    private var continueSection: some View {
        if !continueIds.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                // Chevron only when the page holds more than the row shows.
                // `shown` is the ACTUAL visible count. Home's own cap (10)
                // bites before RowPreview's (12), so deriving it is the only
                // way the rule stays true when either number changes.
                RowHeading(title: "Keep Listening", font: .title2,
                           total: continueIdsAll.count,
                           shown: RowPreview.cut(continueIds).count,
                           destination: MixedRowRoute.continueListening)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        // Preview cap. The row is not the shelf.
                        ForEach(RowPreview.cut(continueIds), id: \.self) { id in
                            continueCard(id)
                        }
                    }
                    .padding(.horizontal)
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }

    /// Resolve a continue id to the matching card: a library book → the book
    /// card, anything else (a podcast episode) → the podcast card.
    @ViewBuilder
    private func continueCard(_ id: String) -> some View {
        // The card itself lives in MixedMediaPage.swift. Row and page share it.
        HomeContinueCard(id: id, playerCoordinator: playerCoordinator,
                         libraryViewModel: libraryViewModel)
            .startElementTint(MediaFamily.kind(for: id, markedForm: ListeningStore.startedForm(id)))
    }

    /// Routines and the lists that mix kinds, as the one name list
    /// (`PlaylistHomeSection`, home `.start`): Start keeps one row of large
    /// cards, Keep Listening. Only the section observes the device lists.
    private var routinesSection: some View {
        PlaylistHomeSection(home: .start, playerCoordinator: playerCoordinator)
    }

    /// "Up Next". The global PlayQueue, same row component as the queue page.
    @ViewBuilder
    private var upNextSection: some View {
        let items = queue.shownIds.compactMap { router.item($0) }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
// The heading OPENS the queue sheet (the row's
                // existing home at the player). The action variant, born for
                // exactly this.
RowHeading<LibraryListRoute>.action("Up Next") { showQueueSheet = true }
                LazyVStack(spacing: 0) {
                    ForEach(items.prefix(5)) { item in
                        PlayQueueRow(item: item, playerCoordinator: playerCoordinator)
                            .startElementTint(MediaFamily.kind(for: item.id, markedForm: ListeningStore.startedForm(item.id)))
                            .padding(.horizontal)
                        Divider().padding(.leading, 88)
                    }
                }
            }
        }
    }

    /// "Recently Played". Albums and stations in ONE row, ordered by
    /// TIME (never a fair interleave: this is a truth row, see
    /// `RecentlyPlayedRow`). Same tiles as before, one heading; a tap plays
    /// in both classes. Albums with an open position stay in Continue. The
    /// boundary is position, not media type.
    /// ONE tile metric for the mixed row. The album size is Start's
    /// reference density; both classes take it, and `alignment: .top` gives
    /// the covers and their captions one baseline.
    private static let recentlyPlayedTileWidth: CGFloat = 150

    /// Reads "Listen Again" once for the row: its preview and what the
    /// SOURCES carry, for the counted chevron. Holdings display follows the
    /// HOLDINGS: a switched-off source stops future traffic, never the view
    /// of what was already heard (the radio effect line promises exactly
    /// that). Called from a task under `ListenAgainKey`, never in drawing:
    /// the row keeps what it read last until the key changes.
    private func readListenAgain() {
        let all = listenAgain(limit: Int.max).entries
        listenAgainShown = Array(all.prefix(RowPreview.limit))
        listenAgainCount = all.count
    }

    /// "Listen Again" with the moment of each entry, where known: the one
    /// reading for the row and for the widget's rows.
    private func listenAgain(limit: Int) -> (entries: [RecentlyPlayedRow.Entry], times: [String: Double]) {
        SharedRows.listenAgain(albums: recentMusicItems, continued: Set(continueIds), limit: limit)
    }

    /// The widget's rows from this pass: "Continue" and "Listen Again" with
    /// their moments, read where the rows read them, handed to the one
    /// writer.
    private func writeWidgetRows(continueMoments: [(id: String, ts: Double)],
                                 episodeProgress: [String: BookProgress]) {
        let again = listenAgain(limit: Self.widgetListenAgainLimit)
        let againMoments = again.entries.map { entry -> (id: String, ms: Double) in
            let id: String
            switch entry {
            case .album(let album): id = album
            case .station(let station): id = station
            case .catalogTrack(let track): id = track
            case .ownList(let list): id = list
            }
            return (id, again.times[id] ?? 0)
        }
        let moments = continueMoments.map { (id: $0.id, ms: $0.ts) } + againMoments
        let stations = Dictionary(radioRecents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = ContinueBySource.rows(of: moments) { id in
            ContinueRowsWriter.card(for: id, entry: libraryViewModel.entry(id: id), item: router.item(id),
                                    station: stations[id],
                                    serverProgress: episodeProgress[id] ?? musicContinueProgress[id])
        }
        let passAtMs = Date().timeIntervalSince1970 * 1000
        Task { await ContinueRowsWriter.write(rows, passAtMs: passAtMs) }
    }

    /// How many "Listen Again" entries the widget's rows draw from.
    private static let widgetListenAgainLimit = 50

    @ViewBuilder
    private var recentlyPlayedSection: some View {
        let entries = listenAgainShown
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                // Now there IS a page. Counted chevron by the rule
                // (only when the sources carry more than the row shows).
                RowHeading(title: "Listen Again", font: .title2,
                           total: listenAgainCount,
                           shown: entries.count,
                           destination: MixedRowRoute.listenAgain)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(entries, id: \.self) { entry in
                            switch entry {
                            case .album(let id):
                                if let item = recentMusicItems.first(where: { $0.id == id }) {
                                    AlbumCell(item: item, width: Self.recentlyPlayedTileWidth,
                                              playerCoordinator: playerCoordinator)
                                        .stackedKind(MediaFamily.kind(for: id))
                                        .frame(width: Self.recentlyPlayedTileWidth,
                                               alignment: .top)
                                        .modifier(ListenAgainRemove(tile: SharedRows.listenAgainTile(id, album: item)))
                                }
                            case .catalogTrack(let id):
                                CatalogTrackCell(itemId: id,
                                                 width: Self.recentlyPlayedTileWidth,
                                                 playerCoordinator: playerCoordinator)
                                    .stackedKind(MediaFamily.kind(for: id, markedForm: ListeningStore.startedForm(id)))
                            case .ownList(let id):
                                if let list = SharedRows.listenAgainList(id) {
                                    OwnListTile(list: list, width: Self.recentlyPlayedTileWidth,
                                                playerCoordinator: playerCoordinator)
                                        .stackedKind(.music)
                                        .frame(width: Self.recentlyPlayedTileWidth, alignment: .top)
                                        .modifier(ListenAgainRemove(tile: SharedRows.listenAgainTile(id)))
                                }
                            case .station(let id):
                                if let station = radioRecents.first(where: { $0.id == id }) {
                                    // The ROW's metric, not the class's.
                                    // The album size is Start's density, and a
                                    // mixed row with two sizes reads as torn.
                                    // A TILE navigates, a CARD plays. The
                                    // line runs along the component shape,
                                    // not along the surface.
                                    RadioStationCard(station: station,
                                                     playerCoordinator: playerCoordinator,
                                                     width: Self.recentlyPlayedTileWidth,
                                                     onRemoveFromRecents: {
                                                         RadioStore.removeRecentNoting(station)
                                                     })
                                        .stackedKind(.radio)
                                        .frame(width: Self.recentlyPlayedTileWidth,
                                               alignment: .top)
                                }
                            }
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    /// "Latest Episodes". See `LatestEpisodesGrid` (shared with the
    /// podcast tab).
    @ViewBuilder
    private var latestEpisodesSection: some View {
        if !recentEpisodeItems.isEmpty {
            // The SHARED grid. Identical on the podcast tab.
            LatestEpisodesGrid(items: recentEpisodeItems, playerCoordinator: playerCoordinator,
                               coListened: recentEpisodeCoListened)
                .startElementTint(.podcasts)
        }
    }

    /// "Discover" (stage 1: podcast shows): one row from the existing
    /// RecommendationsStore (PodcastIndex/charts, same as the podcast tab),
    /// with an HONEST reason as the subtitle. Derived locally only. Already
    /// subscribed shows never appear (filtered again at render time, the pool
    /// may predate a subscription). The corner control is the SAME subscribe
    /// flow as the podcast tab's Discover grid; the tile tap opens that grid.
    /// Browse shows while any of its three shares is switched on.
    private var browseVisible: Bool {
        recommendationsEnabled || discoverMusicRowVisible || discoverBooksRowVisible
    }

    /// The three shares, each empty while its switch is off, in Start's
    /// order (`BrowseMix.startShares`: books, shows, music) and mixed rank by
    /// rank. The music share interleaves classical, Jamendo and Musopen with
    /// Start's own seed, the book share alternates audiobook and radio play,
    /// an audiobook first (`CatalogMix.tiles(for: .home)`).
    private var browseShares: [[BrowseTile]] {
        let recommended = recommendationsEnabled ? discoverShown.map(BrowseTile.recommendation) : []
        let rows = freeCatalogStore.rows
        let music = discoverMusicRowVisible
            ? Self.musicShare(of: rows, musopen: AppStorageKeys.musopenActive).map(BrowseTile.music)
            : []
        let books = discoverBooksRowVisible
            ? CatalogMix.tiles(for: .home, rows: freeCatalogStore.sourceRows).map(BrowseTile.catalog)
            : []
        return BrowseMix.startShares(recommended: recommended, music: music, books: books)
    }

    /// The free music of Start: classical, Jamendo and Musopen in turn.
    static func musicShare(of rows: FreeCatalogLoader.Rows, musopen: Bool) -> [LibraryItem] {
        HomeSections.interleave([CatalogMix.ordered(rows.classical, for: .musicHome),
                                 CatalogMix.ordered(rows.freeMusic, for: .musicHome),
                                 musopen ? CatalogMix.ordered(rows.musopen, for: .musicHome) : []],
                                limit: RowPreview.limit)
    }

    /// A share that is on but stands empty says why in the log (the page
    /// says it on screen; Start drops the share).
    private var browseDropReasons: [String] {
        let shares = browseShares
        let failures = freeCatalogStore.sourcesFailures
        func share(_ name: BrowseMix.Share) -> [BrowseTile] { shares[BrowseMix.Share.allCases.firstIndex(of: name) ?? 0] }
        return [
            BrowseMix.dropReason(.recommended, enabled: recommendationsEnabled, isEmpty: share(.recommended).isEmpty,
                                 failure: nil),
            BrowseMix.dropReason(.music, enabled: discoverMusicRowVisible, isEmpty: share(.music).isEmpty,
                                 failure: freeCatalogStore.rows.freeMusicProblem),
            BrowseMix.dropReason(.books, enabled: discoverBooksRowVisible, isEmpty: share(.books).isEmpty,
                                 failure: failures.isEmpty ? nil
                                    : failures.keys.map(\.rawValue).sorted().joined(separator: ",")),
        ].compactMap { $0 }
    }

    private var browseSection: some View {
        StartBrowse(tiles: BrowseMix.interleave(browseShares, limit: RowPreview.limit * 2), dropReasons: browseDropReasons,
                    reason: { reasonText(recommendations.reason(for: $0)) },
                    playerCoordinator: playerCoordinator)
    }

    private func reasonText(_ reason: PodcastRecommendationsStore.Reason) -> String {
        PodcastRecommendationsStore.reasonLine(reason)
    }

    /// "Rediscover": daily-rotated local picks, horizontally
    /// scrollable with the full candidate pool. Hidden without candidates.
    @ViewBuilder
    private var rediscoverSection: some View {
        if !rediscoverPicks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
RowHeading(title: "Rediscover",
                           total: rediscoverPool.count,
                           shown: RowPreview.cut(rediscoverPicks).count,
                           destination: MixedRowRoute.rediscoverPool)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(RowPreview.cut(rediscoverPicks), id: \.id) { pick in
                            rediscoverTile(pick)
                                // Screen-relative slots + peek instead of
                                // the fixed 140 pt.
                                .cardRowSlot()
                        }
                    }
                    .padding(.horizontal)
                }
                .rowReachesUnderSideColumn()
            }
        }
    }

    private func rediscoverTile(_ pick: RediscoverSections.Pick) -> some View {
        // Shared with the pool page. One tile.
        RediscoverTile(pick: pick, playerCoordinator: playerCoordinator,
                       libraryViewModel: libraryViewModel)
            .startElementTint(MediaFamily.kind(for: pick.id))
    }

    /// "Recently Added": newly added books AND albums in one horizontal shelf,
    /// ranked by added time. Each tile is its own tab's component. BookGridCell
    /// for a book, AlbumCell for an album. At one shared width so the mixed row
    /// stays even. No Home-specific tile.
    @ViewBuilder
    private var recentlyAddedSection: some View {
        if !recentlyAddedItems.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                RowHeading(title: "Recently Added",
                           total: recentlyAddedAll.count,
                           shown: RowPreview.cut(recentlyAddedItems).count,
                           destination: MixedRowRoute.recentlyAdded)
                ScrollView(.horizontal) {
                    // LazyHStack (was eager). The lazy variant used to freeze
                    // the shelf height on the first cell and clip taller ones. An
                    // EXPLICIT per-cell height fixes that: the cover is a fixed 150,
                    // the text block scales with Dynamic Type, so every cell is the
                    // same height and none clips.
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(RowPreview.cut(recentlyAddedItems)) { item in
                            recentlyAddedTile(item)
                                .frame(width: 150, height: recentlyAddedCellHeight, alignment: .top)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }


    /// A recently-added id resolves to a library book → the book grid cell,
    /// otherwise (an album) → the album cell.
    @ViewBuilder
    private func recentlyAddedTile(_ item: LibraryItem) -> some View {
        HomeRecentlyAddedTile(item: item, playerCoordinator: playerCoordinator,
                              libraryViewModel: libraryViewModel)
            .startElementTint(MediaFamily.kind(for: item.id))
    }

    // MARK: - Snapshot compute (off the body)

    private func compute() async {
        // The sources do not hold each other hostage. Every await
        // below used to sit in ONE serial chain in front of ONE apply, so a
        // hanging source (an unreachable homeserver!) kept the WHOLE start
        // page empty. "source instead of start", the hostage class one
        // level up from "section instead of tab". The refresh KICKS now and
        // is awaited with a budget: what is there appears, what is missing
        // is missing (the serverless principle holds for Start too), and a
        // late source lands in its own apply through the calm gate.
        // Sections land INDEPENDENTLY: what is local is there
        // NOW. The radio recents are a synchronous defaults read; making
        // them wait for the music server (which is what the single apply at
        // the end did) is exactly that hostage situation.
        // Holdings, not source: the stored stations resolve locally
        // (whole objects incl. stream URL), so the view of them never
        // hangs on the source switch.
        let localRadio = RadioStore.recents()
        if !localRadio.isEmpty, radioRecents.isEmpty {
            ScrollCalm.run {
                radioRecents = localRadio
                ready = true          // the page is usable with what it has
            }
        }
        // The independent sources start TOGETHER. Otherwise their budgets
        // add up (three dead music calls = three budgets before anything
        // renders). Started here, awaited where each result is needed: the
        // wait becomes the SLOWEST source, not their sum.
        let musicProvider = AppSession.shared.musicProvider
        // A LATE result does not expire. It applies itself through
        // the same calm gate, so the row fills up by itself instead of
        // waiting for a tab switch (the recompute token only changes there).
        // No answer (a failure, or the budget ran out) is nil, never an
        // empty row: it keeps what landed, and the pass number keeps a late
        // answer of an older pass from replacing a newer one.
        let pass = lateMusic.beginPass()
        async let musicProgressTask = SourceBudget.value(
            default: [String: BookProgress]?.none,
            onLate: { late in await MainActor.run { LateMusicValues.shared.setProgress(late, pass: pass) } }
        ) {
            await Self.answer("progress") { try await LateMusicValues.shared.stands(from: musicProvider) }
        }
        async let newAlbumsTask = SourceBudget.value(
            default: [LibraryItem]?.none,
            onLate: { late in await MainActor.run { LateMusicValues.shared.setNewAlbums(late, pass: pass) } }
        ) {
            await Self.answer("newest") { try await musicProvider.albumShelf(shelf: .newest, size: 12) }
        }
        async let recentMusicTask = SourceBudget.value(
            default: [LibraryItem]?.none,
            onLate: { late in await MainActor.run { LateMusicValues.shared.setShelf(late, pass: pass) } }
        ) {
            await Self.answer("recent") { try await musicProvider.albumShelf(shelf: .recent, size: 12) }
        }
        async let freeRowsTask: Void = SourceBudget.run { await freeCatalogStore.ensureLoaded() }
        async let freeSourcesTask: Void = SourceBudget.run { await freeCatalogStore.ensureSourcesLoaded() }
        // The catalogue rows the database kept are there NOW, like the radio
        // recents above: the page is usable with them before any fetch
        // answers, also without a network.
        await freeCatalogStore.restore()
        if freeCatalogStore.hasKeptRows, !ready {
            ScrollCalm.run { ready = true }
        }

        await SourceBudget.run { await PodcastSubscriptions.shared.ensureLoaded() }
        await SourceBudget.run { await ABSPodcastProvider.shared.refreshIfStale() }
        let shows = PodcastAutoContinue.allShows()
        let snapshot = PodcastSections.snapshot(shows: shows)
        let sections = await PodcastSections.computeDetached(shows: shows, snapshot: snapshot)

        // Continue: in-progress books and episodes, by last played.
        let hidden = ContinueHiddenStore.markers()
        // Every source on ONE clock (ms), so the row ranks by the real
        // moment across books, episodes and albums.
        let streams = SharedRows.continueStreams(books: libraryViewModel.continueListening,
                                                 episodes: sections.nextUp, hidden: hidden)
        let books = streams.books
        // Rediscover's "paused" source needs exactly what Continue DROPPED, so
        // it reads the unfiltered list. Feeding it the filtered one (as it did
        // once) silently emptied that source: the age
        // cutoff removed the old entries from Continue, and Rediscover never
        // saw them either. The titles fell out of BOTH rows instead of moving
        // from one to the other.
        // Manually hidden titles stay out of Rediscover too: the user pushed
        // them away on purpose, and a suggestion row would hand them straight
        // back. What the AGE cutoff dropped is a different case. That is
        // exactly what Rediscover is for.
        let pausedCandidates = libraryViewModel.continueAll
            .filter { !ContinueHidden.isHidden(id: $0.id,
                                               lastUpdate: $0.progress?.lastUpdate ?? 0,
                                               markers: hidden) }
            // Rediscover asks for what PAUSED: the stands, never "playing".
            .map { (id: $0.id, ts: HomeSections.normalizedMs($0.progress?.lastUpdate ?? 0)) }
        let episodes = streams.episodes
        let episodeProgress = ABSPodcastProvider.shared.episodeProgress
        // The music server is the source that vanished with the Tiny. Its
        // absence must cost the start page nothing but the music rows.
        let musicProgressAnswer = await musicProgressTask
        let musicProgress = musicProgressAnswer ?? lateMusic.progress
        // Music never stands in Continue: a started album and every heard
        // server playlist go to "Listen Again" (with its position, the
        // resume is unchanged; the one form question, asked once here).
        let startedMusic = RecentlyPlayedRow.musicCandidates(
            progress: musicProgress,
            kind: { key in
                let kind = AppSession.shared.musicProvider(for: key).kind(of: key)
                return kind == .playlist ? .playlist : kind == .album ? .album : nil
            },
            plays: PlaylistPlaysStore.moments(), hidden: hidden)
            .map { (id: $0, ts: HomeSections.lastPlayedMs(
                local: 0, server: musicProgress[$0]?.lastUpdate ?? 0,
                playingNowMs: PlayingNow.momentMs(forId: $0))) }
        let startedAlbumIds = HomeSections.turnedAway(startedMusic)
        // Row limit 10 (landscape/iPad show 4–5 cards).
        let episodesShown = streams.episodesShown
        // The same ranking WITHOUT the row's curation. The page shows
        // everything that is actually in progress, the row shows a preview of it.
        let (rankedContinue, allContinue) = HomeSections.continueRanking(books: books, episodes: episodesShown)
        // The Continue row says why it is empty: without this line a missing
        // row is indistinguishable from a row whose every candidate was
        // filtered out. Per stream: what went IN and what was LEFT, plus what
        // each filter took.
        Logger.library.notice("""
            HOME continue row=\(rankedContinue.count, privacy: .public) \
            all=\(allContinue.count, privacy: .public) \
            books=\(books.count, privacy: .public) \
            eps=\(episodes.count, privacy: .public)/\(episodesShown.count, privacy: .public) \
            music=\(startedMusic.count, privacy: .public) \
            hiddenMarks=\(hidden.count, privacy: .public)
            """)

        // "Latest Episodes": the newest episode of each show, newest first.
        // The shared pure derivation, capped at 30 so the six-row expansion
        // has content (a cap of 8 starved it).
        let episodeIds = SharedRows.newEpisodeIds()

        // "Recently Added": newly added books + newly added albums (the
        // "newest" shelf, best-effort. Empty without a music server). Both inputs
        // are already recency-ordered; a FAIR interleave keeps both libraries
        // present (a pure time sort let the music library's fresher timestamps take
        // every slot, so books vanished).
        let bookItems = libraryViewModel.recentlyAdded.map(\.item)
        let newAlbumsAnswer = await newAlbumsTask
        let newAlbums = newAlbumsAnswer ?? lateMusic.newAlbums
        // Recently played music. The ONE provider access point again. The
        // started albums and playlists, which never stand in Continue, join
        // it here, so "Listen Again"
        // carries every album with a position too, ranked by that moment.
        let recentMusicAnswer = await recentMusicTask
        let recentMusicShelf = recentMusicAnswer ?? lateMusic.shelf
        let knownAlbumIds = Set(recentMusicShelf.map(\.id))
        // The ONE resolver of this pass, for the albums and the episodes.
        let resolveItem = router.item
        // A started playlist is known to the provider only after it was
        // searched or opened in this session; the shelves above bring albums
        // only. So what does not resolve is fetched (the detail fills the
        // provider's item cache), under the surface budget, capped, an id that
        // failed waits its holdback, and a late answer joins the row by
        // itself; the count after resolving is what the row really carries.
        let pendingStarted = startedAlbumIds.subtracting(knownAlbumIds).sorted()
        let toFetch = ListenAgainFetch.planPass(pendingStarted.filter { resolveItem($0) == nil })
        await ListenAgainFetch.fetchPass(toFetch, resolve: { router.item($0) }) { id in
            do {
                _ = try await router.provider(id).fetchItemDetail(itemId: id)
            } catch {
                Logger.library.notice("HOME listenAgain fetch failed item=\(id, privacy: .private(mask: .hash)) reason=\(FailureReason.of(error), privacy: .public)")
            }
            return await router.item(id) != nil
        }
        let started = HomeSections.resolveStarted(pendingStarted, resolve: resolveItem)
        let startedAlbums = started.items
        Logger.library.notice("""
            HOME listenAgain started=\(pendingStarted.count, privacy: .public) \
            resolved=\(started.items.count, privacy: .public) \
            asked=\(toFetch.count, privacy: .public) \
            missing=\(started.missing.count, privacy: .public)
            """)
        // Free-catalog rows load HERE (compute always runs). Once
        // per session, but retried while empty (a failed first pass heals on
        // the next recompute instead of deciding forever).
        // The fill lives in the shared store now.
        await freeRowsTask
        // The mixed audiobooks row needs the catalog SOURCE rows too.
        // Same rule as above (below-the-fold .task is unreliable, compute
        // always runs; idempotent, so a podcast-tab visit costs nothing).
        // This deliberately widens the old "not in the Home pass" line: the
        // row now RENDERS on Start, so Start owns a load kick.
        await freeSourcesTask
        let byId = Dictionary((bookItems + newAlbums).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let mergedIds = HomeSections.interleave([bookItems.map(\.id), newAlbums.map(\.id)], limit: 12)
        // Uncapped counterpart for the page behind the row.
        let allAddedIds = HomeSections.interleave(
            [bookItems.map(\.id), newAlbums.map(\.id)], limit: 200)
        // Resolved through the SAME `byId` the row uses. One source, so the
        // page can never come up shorter than its own preview.
        let allAddedItems = allAddedIds.compactMap { byId[$0] }

        // Precompute the continue-card accents before they render.
        await CoverPrewarm.run(rankedContinue.map { router.coverURL($0) })
        let rediscover: [RediscoverSections.Pick]
        var pool = RediscoverSections.Pool()
        if rediscoverRowVisible {
            (rediscover, pool) = computeRediscover(
                bookContinue: pausedCandidates, episodeContinue: episodesShown,
                visibleContinue: Set(rankedContinue))
        } else {
            rediscover = []
        }
        if recommendationsEnabled {
            await SourceBudget.run { await recommendations.refreshIfNeeded() }
        }
        let episodeItems = episodeIds.compactMap(resolveItem)
        let coListenedNow = CoListenedShows.current()
        let addedItems = mergedIds.compactMap { byId[$0] }
        let initialFill = !ready
        let apply: @MainActor () -> Void = {
            // Only the newest pass lands: a later one that overtook this
            // one while it computed brings its own rows.
            guard HomePass.mayApply(pass: pass, latest: lateMusic.latestPass) else { return }
            // Read now, not when the pass began: a change it slept through
            // would be taken back.
            radioRecents = RadioStore.recents()
            continueIds = rankedContinue
            continueIdsAll = allContinue
            recentlyAddedAll = allAddedItems
            // Each answer of this pass, or nil to keep what landed.
            lateMusic.setProgress(musicProgressAnswer, pass: pass)
            lateMusic.setNewAlbums(newAlbumsAnswer, pass: pass)
            lateMusic.setShelf(recentMusicAnswer, pass: pass)
            lateMusic.setStartedAlbums(startedAlbums, pass: pass)
            recentEpisodeItems = episodeItems
            recentEpisodeCoListened = coListenedNow
            recentlyAddedItems = addedItems
            rediscoverPicks = rediscover
            rediscoverPool = pool
            withAnimation(initialFill ? .easeOut(duration: 0.25) : nil) { ready = true }
            // From a library not read yet a title does not resolve and would
            // drop out of the widget's rows.
            if HomePass.mayWriteWidget(libraryLoaded: libraryViewModel.resolvedOnce) {
                writeWidgetRows(continueMoments: books + episodesShown, episodeProgress: episodeProgress)
            }
        }
        // Layout-shift fix: same calm gate as the other libraries. A landed
        // recompute never reshapes Home mid-scroll.
        if initialFill { apply() } else { ScrollCalm.run(apply) }
    }

    /// A music source of the start page as an answer: nil when it failed,
    /// with a line, so a failure never stands in for an empty row.
    nonisolated private static func answer<T: Sendable>(_ label: StaticString,
                                                         _ work: () async throws -> T) async -> T? {
        do {
            return try await work()
        } catch {
            Logger.library.notice("HOME music \(String(describing: label), privacy: .public) no answer reason=\(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }

    /// Assemble the three candidate sources (mixed media types) and let
    /// the pure logic pick. Timestamps normalized to seconds.
    private func computeRediscover(
        bookContinue: [(id: String, ts: Double)],
        episodeContinue: [(id: String, ts: Double)],
        visibleContinue: Set<String>
    ) -> ([RediscoverSections.Pick], RediscoverSections.Pool) {
        // (a) paused: started books + episodes, EXCLUDING what the Continue
        // carousel already shows (no doubles on one page).
        let paused = (bookContinue + episodeContinue)
            .filter { !visibleContinue.contains($0.id) }
            .map { (id: $0.id, lastPlayed: Self.seconds($0.ts)) }
        // (b) unheard additions (books; albums have no reliable local addedAt).
        let unheard = libraryViewModel.entries
            .filter { !($0.progress?.isStarted ?? false) && !($0.progress?.countsAsFinished ?? false) }
            .compactMap { entry -> (id: String, addedAt: Double)? in
                guard let added = entry.item.addedAt else { return nil }
                return (entry.id, Self.seconds(added))
            }
        // (c) the next UNSTARTED volume after a finished predecessor.
        let seriesNext = libraryViewModel.entries
            .filter { $0.progress?.countsAsFinished ?? false }
            .compactMap { finished -> (id: String, volume: Int)? in
                guard let next = libraryViewModel.nextInSeries(after: finished.id),
                      !(next.progress?.isStarted ?? false) else { return nil }
                return (next.id, RediscoverSections.volume(fromSeriesName: next.item.media?.metadata?.seriesName) ?? 0)
            }
        // Subscribed shows LONG unheard that still hold unplayed
        // episodes. Last listen per feed from the local listen log (the same
        // "no profile leaves the device" base), threshold shared in picks().
        let log = PodcastListenLog.shared.entries
        // Only OBSERVED listens (stamped transitions) date a feed.
        // Backfill bookkeeping does not, otherwise every backfilled show
        // looks freshly heard for weeks.
        var lastByFeed: [String: Double] = [:]
        for entry in log.values where !entry.feedURL.isEmpty && entry.hasObservedTime {
            lastByFeed[entry.feedURL] = max(lastByFeed[entry.feedURL] ?? 0, entry.playedAt)
        }
        // The qualifying condition is UNPLAYED EPISODES, not the
        // presence of a log entry. A show never heard since the log exists
        // rides along with an unknown date instead of being dropped.
        let showsDormant = PodcastSubscriptions.shared.shows.compactMap { show -> (id: String, lastPlayed: Double?)? in
            guard show.episodes.contains(where: { log[$0.guid]?.isPlayed != true }) else { return nil }
            return (Self.showPickPrefix + show.feedURL, lastByFeed[show.feedURL].map(Self.seconds))
        }
        let now = Date()
        // Picks AND pool from the same inputs. The row shows the
        // daily rotation, the page shows the pool (one filter source).
        let picks = RediscoverSections.picks(
            paused: paused, unheard: unheard, seriesNext: seriesNext,
            showsDormant: showsDormant,
            now: now, daySeed: RediscoverSections.daySeed(for: now),
            limit: Self.rediscoverPoolLimit)
        let pool = RediscoverSections.pool(
            paused: paused, unheard: unheard, seriesNext: seriesNext,
            showsDormant: showsDormant, now: now)
        return (picks, pool)
    }

    /// Show picks ride the feed URL behind a marker prefix.
    static let showPickPrefix = "rediscover-show:"

    /// The horizontal row carries the full pool, capped so it stays a row.
    private static let rediscoverPoolLimit = 24

    /// ABS timestamps are milliseconds since 1970. Normalize to seconds.
    private static func seconds(_ ts: Double) -> Double { EpochStamp.seconds(ts) }
}


/// THE Rediscover tile. Row AND pool page render it.
struct RediscoverTile: View {
    @Environment(\.itemRouter) private var router
    let pick: RediscoverSections.Pick
    @ObservedObject var playerCoordinator: PlayerCoordinator
    let libraryViewModel: LibraryViewModel
    @Environment(\.pushPodcastRoute) private var pushRoute
    @Environment(\.pushBookDetail) private var pushBook
    @Environment(\.pushFreeAudiobooksRoute) private var pushFreeAudiobooksRoute
    @Environment(\.catalogFacts) private var catalogFacts

    var body: some View {
        // The shared scope is the ONE observer of download/network state;
        // show picks open the SHOW page.
        if pick.id.hasPrefix(HomeView.showPickPrefix) {
            let feedURL = String(pick.id.dropFirst(HomeView.showPickPrefix.count))
            if let show = PodcastSubscriptions.shared.shows.first(where: { $0.feedURL == feedURL }) {
                MediaTile(
                    title: show.title,
                    subtitle: Self.subtitle(pick.reason),
                    coverURL: show.artworkURL.flatMap { URL(string: $0) },
                    placeholderSystemImage: "mic",
                    lock: PodcastSubscriptions.shared.lock(feedURL: feedURL),
                    onTap: { pushRoute(.show(feedURL: feedURL)) }
                )
                .stackedKind(.podcasts)
            }
        } else if let entry = libraryViewModel.entry(id: pick.id) {
            MediaAvailabilityScope(itemId: entry.id) { unavailable in
                MediaTile(
                    title: entry.item.title,
                    subtitle: Self.subtitle(pick.reason),
                    coverURL: router.coverURL(entry.id),
                    placeholderSystemImage: "book.closed",
                    lock: .none,
                    progress: (entry.progress?.isStarted ?? false) ? entry.progress?.fraction : nil,
                    unavailable: unavailable,
                    onTap: { pushBook(entry.id) }
                ) {
                    MediaTilePlayBadge { Task { await playerCoordinator.open(item: entry.item) } }
                }
                .stackedKind(MediaFamily.kind(for: entry.id, markedForm: ListeningStore.startedForm(entry.id)))
            }
        } else if let item = router.item(pick.id) {
            MediaAvailabilityScope(itemId: item.id) { unavailable in
                MediaTile(
                    title: item.title,
                    subtitle: Self.subtitle(pick.reason),
                    coverURL: router.coverURL(item.id),
                    lock: PodcastSubscriptions.shared.lock(feedURL: PodcastShowSources.show(forEpisodeId: item.id)?.feedURL ?? ""),
                    progress: podcastPlayState(for: item).progressFraction,
                    unavailable: unavailable,
                    // A catalogue title opens its own page, an episode its.
                    onTap: {
                        if let page = catalogFacts.page(of: item.id) {
                            pushFreeAudiobooksRoute(page)
                        } else {
                            pushRoute(.episode(itemId: item.id))
                        }
                    }
                ) {
                    MediaTilePlayBadge { Task { await playerCoordinator.open(item: item) } }
                }
                .stackedKind(MediaFamily.kind(for: item.id))
            }
        }
    }

    static func subtitle(_ reason: RediscoverSections.Reason) -> String {
        switch reason {
        case .paused(let weeks):
            return String(localized: "Paused for \(weeks) weeks")
        case .unheardSince(let added):
            return String(localized: "Unheard since \(added.formatted(.dateTime.month(.wide).year()))")
        case .nextInSeries(let volume):
            return volume > 0
                ? String(localized: "Volume \(volume) of your series")
                : String(localized: "Next volume of your series")
        case .showDormant(let weeks):
            return String(localized: "Not listened for \(weeks) weeks")
        case .showDormantUnknown:
            return String(localized: "Long unheard, new episodes waiting")
        }
    }
}

/// The pool IS the page: the FULL candidate pool, unshuffled,
/// grouped by source. The page turns "today for you" into browsable.
struct RediscoverPoolPage: View {
    let pool: RediscoverSections.Pool
    @ObservedObject var playerCoordinator: PlayerCoordinator
    let libraryViewModel: LibraryViewModel

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 16, alignment: .top)]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: TabContentLayout.sectionSpacing) {
                section("Paused", picks: pool.paused)
                section("Lying unheard", picks: pool.unheard)
                section("Next in your series", picks: pool.seriesNext)
                section("Dormant shows", picks: pool.showsObserved + pool.showsUnknown)
            }
            .padding(.top, TabContentLayout.topInset)
            .bottomBarClearance()
        }
        .navigationTitle(Text("Rediscover"))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, picks: [RediscoverSections.Pick]) -> some View {
        if !picks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                RowHeading.plain(title)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                    ForEach(picks, id: \.id) { pick in
                        RediscoverTile(pick: pick, playerCoordinator: playerCoordinator,
                                       libraryViewModel: libraryViewModel)
                    }
                }
                .padding(.horizontal)
            }
        }
    }
}

/// "Nothing here yet", while no row of Start holds anything. It observes the
/// device lists as their section does, so a list that comes takes it away.
private struct StartEmptyState: View {
    let rows: StartRows
    @ObservedObject private var maerPlaylists = MaerPlaylists.shared

    private var all: StartRows {
        var all = rows
        all.lists = !PodcastFolder.nameLists(SharedRows.playlists(at: .start), itemIds: \.itemIds).isEmpty
        return all
    }

    var body: some View {
        if all.holdNothing {
            EmptyStateView(
                "Nothing here yet",
                systemImage: "house",
                description: Text("Start listening. Your books, podcasts and music show up here.")
            )
            .frame(maxWidth: .infinity, minHeight: 240)
        }
    }
}
