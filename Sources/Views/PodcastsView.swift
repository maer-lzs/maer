// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import Combine
import UIKit
import OSLog

/// A tile in "Recently updated" (Apple Podcasts style): show + time of the last
/// update + number of new episodes since the last played one.
nonisolated struct RecentShowInfo: Identifiable {
    let show: PodcastShow
    let lastUpdated: Double   // ms epoch of the newest episode
    let newCount: Int
    /// The show has at least one downloaded episode.
    var hasDownloads: Bool = false
    /// Total unplayed episodes (drives "Most Unplayed" sort + filter).
    var unplayedCount: Int = 0
    /// The show's feed key, taken once when the info is built (off the main
    /// thread in `PodcastSections`), so no drawing normalises an address.
    let feedKey: String
    var id: String { show.id }

    init(show: PodcastShow, lastUpdated: Double, newCount: Int, hasDownloads: Bool = false, unplayedCount: Int = 0) {
        self.show = show
        self.lastUpdated = lastUpdated
        self.newCount = newCount
        self.hasDownloads = hasDownloads
        self.unplayedCount = unplayedCount
        self.feedKey = PodcastIdentity.feedKey(show.feedURL)
    }

    /// The shows of the loose grid: a show in a folder of `lists` stands
    /// in its folder, not here (`PodcastFolder.loose`).
    static func loose(_ infos: [RecentShowInfo], lists: [[String]]) -> [RecentShowInfo] {
        let kept = Set(PodcastFolder.loose(infos.map(\.feedKey), folded: PodcastFolder.foldedShows(in: lists)))
        return infos.filter { kept.contains($0.feedKey) }
    }

    /// The shows of a folder in the folder's order.
    static func inFolder(_ infos: [RecentShowInfo], entries: [String]) -> [RecentShowInfo] {
        let byKey = Dictionary(infos.map { ($0.feedKey, $0) }, uniquingKeysWith: { first, _ in first })
        return entries.compactMap(PodcastFolder.feedKey(of:)).compactMap { byKey[$0] }
    }
}

/// What the Podcasts tab says at its top while it holds no show.
nonisolated enum PodcastsEmptyState: Equatable {
    case nothing, reading, unread, empty

    /// `serverRead`: Audiobookshelf answered, or is no source.
    /// `asked`: the question the tab asked the server and saw end, nil before
    /// the first; `now`: the one it would ask now. A source switched on or a
    /// sign-in is a new question, and the end of the old one says nothing.
    static func of(hasShows: Bool, hasDownloads: Bool, serverRead: Bool, asked: String?, now: String) -> PodcastsEmptyState {
        if hasShows || hasDownloads { return .nothing }
        if serverRead { return .empty }
        return asked == now ? .unread : .reading
    }
}

/// Podcast tab in Apple Podcasts style: at the top a row of large "Up Next"
/// cards (newest episodes as eye-catchers), below it a compact show row to
/// browse and the full episode list. Episodes are normal `LibraryItem`s and run
/// through the coordinator.
struct PodcastsView: View {
    @Environment(\.itemRouter) private var router
    @ObservedObject var playerCoordinator: PlayerCoordinator
    /// False while the tab is mounted but hidden (kept alive for fast
    /// switching): the section recompute is skipped then and re-fires on
    /// becoming visible (isActive is part of the recompute token).
    var isActive: Bool = true
    /// Whether Audiobookshelf is signed in, handed in by the host, which
    /// observes the session: signing in and out switches the Browse form
    /// of the tab (`hasPodcastServer`).
    var absSignedIn: Bool = false
    /// The settings the tab reads, handed in by its shell (`PodcastsTab`),
    /// which holds them as `@AppStorage`.
    var settings = PodcastsTabSettings()
    @ObservedObject private var subs = PodcastSubscriptions.shared
    // The mixed catalog row renders from the calm-gated store
    // (sourceRows applies via runWhenCalm. No layout shift mid-scroll).
    @ObservedObject private var freeCatalogStore = FreeCatalogStore.shared
    // The tab root does NOT observe the noisy stores (progress store = every
    // playback save, DownloadManager = every download progress tick, ABS
    // provider): each publish would draw the WHOLE tab again. The sections
    // recompute through `taskOnPodcastChange`, which observes the
    // deduplicating scope; rows/tiles observe at leaf level.
    @ObservedObject private var recommendations = PodcastRecommendationsStore.shared

    /// Non-observing store handle (reads only). A changed ABS show list moves
    /// the scope's token, the task rewrites the section state, and that state
    /// re-renders the tab.
    private var absPodcast: ABSPodcastProvider { ABSPodcastProvider.shared }
    /// See HomeView. Hiding an episode must redraw this row.
    @State private var hiddenRevision = 0

    /// Shows of all podcast sources, each once. The rule lives in
    /// `PodcastShowSources`; a changed list reaches the body through the
    /// sections `taskOnPodcastChange` recomputes.
    private var allShows: [PodcastShow] { PodcastShowSources.active() }

    // Section contents are NOT computed synchronously in the body (that
    // stuttered on tab switch) but filled in a `.task`. The tab appears
    // immediately, the sections come a frame later.
    @State private var nextUp: [LibraryItem] = []           // "Continue" (large cards)
    @State private var allRecentShows: [RecentShowInfo] = []   // "Recently updated" (show grid)
    /// The folders: a show in one leaves the loose grid, at once.
    @ObservedObject private var playlistStore = MaerPlaylists.shared
    private var recentShows: [RecentShowInfo] {
        RecentShowInfo.loose(allRecentShows, lists: playlistStore.playlists.map(\.itemIds))
    }
    /// The numbers of the folders, over every show they may hold.
    @State private var folderCounts = PodcastFolderCounts()
    /// The tab's own question to Audiobookshelf came to its end.
    @State private var askedServer: String?
    @State private var askingServer: Task<Void, Never>?
    /// The mirrored group's shows (their OWN row; split in compute).
    @State private var mirroredShows: [RecentShowInfo] = []
    @State private var downloaded: [LibraryItem] = []
    /// Newest episode per show for the SHARED latest-episodes grid
    /// (same derivation and tile as Home).
    @State private var latestItems: [LibraryItem] = []
    /// The co-listened shows as their own row, newest episode each,
    /// the most recently heard first; same grid and tile as Latest Episodes.
    @State private var coListenedItems: [LibraryItem] = []
    /// The co-listened shows of the last computation, for the grids' tiles.
    @State private var coListenedForGrid: [CoListened.Show] = []
    /// The paid shows, taken in the task (`PremiumShows`), never in drawing.
    @State private var premiumShows: [PodcastShow] = []
    /// The content and moment of the last computation, for the gate.
    @State private var lastComputed: (content: String, at: Date)?
    @State private var showAddPodcasts = false
    /// The login form for a feed that arrived from the account but demands
    /// a sign-in here (placeholder show, nothing persisted).
    @State private var signInTarget: PodcastShow?
    /// The feed not followed whose login waits for the question, while it is shown.
    @State private var consentAddress: String?
    @State private var consentKey: String?
    /// The refused feed a new link is being entered for, and the text.
    @State private var newLinkTarget: String?
    @State private var newLinkText = ""
    /// Why the new link was not followed; the alert says it.
    @State private var newLinkFailure: String?
    @State private var isRefreshing = false
    /// Sections render only once the first complete snapshot exists, or they
    /// would pop in one by one across several recompute passes.
    @State private var sectionsReady = false
    /// Layout-shift: gated snapshot of the recommendations store. A late
    /// arrival routes through the calm gate (a whole-section insert is exactly
    /// the shift; empty→filled counts, no initial-fill exception per section).
    @State private var recommendationItems: [PodcastSearchResult] = []
    private var radioPlaysRowVisible: Bool { settings.radioPlaysRowVisible }
    private var recommendedRowVisible: Bool { settings.recommendedRowVisible }
    /// The two folds: folded in, the mirror's and the premium shows stand
    /// in the subscriptions and their own rows fall away.
    private var pinchflatFolded: Bool { settings.pinchflatFolded }
    private var premiumFolded: Bool { settings.premiumFolded }
    /// The sort chosen on the subscriptions page; the preview follows it.
    private var subscriptionSort: PodcastSortOption { settings.subscriptionSort }
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// What the tab adds to the podcast token: whether it is shown, so the
    /// task runs when it appears, and its own content (a hidden show, the
    /// folds, the sort, the lock index). The store part comes deduplicated
    /// from the scope. The gate (`TabRecomputeGate`) computes only when the
    /// content changed: measured on the simulator, every switch to the tab
    /// computed the sections.
    private var recomputeContent: String {
        PodcastsTabKeys.content(hiddenRevision: hiddenRevision, pinchflatFolded: pinchflatFolded,
                                premiumFolded: premiumFolded, sort: subscriptionSort.rawValue,
                                locks: subs.lockIndex.contentKey)
    }

    private var recomputeExtra: String {
        PodcastsTabKeys.taskExtra(isActive: isActive, content: recomputeContent)
    }

    var body: some View {
        ScrollView {
            if sectionsReady {
                TabSectionStack {
                    // Serverless: the tab opens with DISCOVER as its
                    // core. The former full-screen empty state blanketed the
                    // recommendation and radio-play rows that need no account.
                    // The add path stays, as a section instead of a wall.
                    // A server's shows are not stored: until it answered
                    // nobody knows that there are none.
                    switch PodcastsEmptyState.of(hasShows: PodcastShowSources.hasAny(), hasDownloads: !downloaded.isEmpty,
                                                 serverRead: PodcastShowSources.absShowsRead(), asked: askedServer, now: serverQuestion) {
                    case .nothing:
                        EmptyView()
                    case .reading:
                        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    case .unread:
                        VStack(spacing: 12) {
                            LoadFailedView(form: .line) { Task { await askServerAgain() } }
                            Button("Add Podcasts") { showAddPodcasts = true }
                                .buttonStyle(.bordered)
                        }
                        .padding(.horizontal)
                    case .empty:
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No podcasts yet")
                                .font(.title3).bold()
                            Text("Subscribe to a show or import your subscriptions from Apple Podcasts.")
                                .font(.footnote).foregroundStyle(.secondary)
                            Button("Add Podcasts") { showAddPodcasts = true }
                                .buttonStyle(.borderedProminent)
                        }
                        .padding(.horizontal)
                    }
                    // The order of the tabs: what you are hearing,
                    // the notice when needed, what you heard, your stock,
                    // and the offer from outside at the bottom.
                    nextUpSection
                    // The notice: shows from the other device that could
                    // not be followed here yet.
                    needsSignInSection
                    latestEpisodesSection
                    // The folders under the new episodes and above the
                    // subscriptions: a folder is started more often than
                    // a show is looked for.
                    foldersSection
                    // The server group and Premium are daily stock like the
                    // subscriptions and stand right above them (a switch
                    // folds them into the subscriptions).
                    pinchflatGroupSection
                    premiumSection
                    recentlyUpdatedSection
                    playlistsSection
                    downloadedShelf
                    coListenedSection
                    // Own stock before the shop window: the curation of
                    // feeds stands under everything the person holds. With
                    // stock of its own (a subscription or a server's shows)
                    // its rows fold into the one Browse row, without any
                    // they stand as the podcast sections of the Browse page.
                    switch TabBrowse.form(hasStock: hasPodcastStock) {
                    case .row: browseRow
                    case .sections: catalogSections
                    }
                    historyRow
                }
                .padding(.top, TabContentLayout.topInset)
                .bottomBarClearance()
                .transition(.opacity)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 280)
            }
        }
        // Podcast routes are registered once on the NavigationStack root in
        // LibraryView (the Home tab pushes them too). Not here.
        .sheet(isPresented: $showAddPodcasts) {
            NavigationStack { PodcastSourceView() }
                .softTopScrollEdge()
                // A settings page outside the settings sheet: its rows keep
                // the title's edge at an accessibility size, as there.
                .labelStyle(RowLabelStyle())
                .followsAppearanceChoice()
        }
        .cleartextFeedLoginQuestion(address: $consentAddress) { allowed in
            if allowed, let key = consentKey { subs.retryAdoption(feedKey: key) }
            consentKey = nil
        }
        .alert("Enter new link", isPresented: Binding(
            get: { newLinkTarget != nil }, set: { if !$0 { newLinkTarget = nil } })) {
            TextField("Feed link", text: $newLinkText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Follow") {
                if let key = newLinkTarget {
                    followNewLink(SourcePageWrite.typed(newLinkText), insteadOf: key)
                }
                newLinkTarget = nil
            }
            Button("Cancel", role: .cancel) { newLinkTarget = nil }
        } message: {
            Text("Paste the new link from your subscription. The old one stays out of your devices.")
        }
        .alert("The new link does not work", isPresented: Binding(
            get: { newLinkFailure != nil }, set: { if !$0 { newLinkFailure = nil } })) {
            Button("OK", role: .cancel) { newLinkFailure = nil }
        } message: {
            Text(verbatim: newLinkFailure ?? "")
        }
        .sheet(item: $signInTarget) { show in
            NavigationStack { PremiumFeedEditor(show: show) }
                .softTopScrollEdge()
                .labelStyle(RowLabelStyle())
                .followsAppearanceChoice()
        }
        .reportsBottomBarScroll(active: isActive)   // only the visible tab reports
        .onReceive(NotificationCenter.default.publisher(for: .continueHiddenChanged)) { _ in
            hiddenRevision += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .coListenedChanged)) { _ in
            hiddenRevision += 1
        }
        // The app-start mirror pass. SILENT on
        // every failure (a mesh-only server being away is normal); visible
        // errors live at the manual gesture in the source management.
        // Asked each time the tab is chosen, when the shows change hands and
        // once a held hand-over is done: the tab stays mounted over all
        // three. That it runs once is the pass's own rule.
        .task(id: "\(isActive) \(subs.awaitsHandOver) \(subs.stockTurn)") {
            if isActive { await PinchflatSync.mirrorSilentlyOnce() }
        }
        // Return promptly (stuck indicator otherwise) AND survive the
        // gesture's cancellation. The full refresh (feeds + ABS catalog incl.
        // detail fetches) keeps running as a background task; the sections
        // update reactively via the recompute token when it lands.
        .refreshable {
            let work = Task {
                isRefreshing = true
                defer { isRefreshing = false }
                // The strongest "fetch everything now" gesture left
                // OUT the very reconcile people wait for (subscriptions,
                // premium feeds, removals). Only the background service did
                // it. Reconcile FIRST, so freshly adopted shows are loaded by
                // the refresh that follows. Existing path, in-flight-safe.
                await GPodderSync.shared.reconcile()
                await subs.refreshAll()
                await absPodcast.refresh()
            }
            try? await Task.sleep(nanoseconds: 600_000_000)
            _ = work
        }
        .overlay(alignment: .top) {
            if isRefreshing { RefreshActivityPill() }
        }
        .task {
            guard await tabSettled() else { return }
            await askServer()                                // ABS catalog (throttled)
            await GPodderSync.shared.autoReconcileIfNeeded()       // reconcile gpodder subscriptions
            // The mirror of local subscriptions onto Audiobookshelf runs only
            // on the button of the source page (`PodcastSubscriptionSync`).
            await recommendations.refreshIfNeeded()               // recommendations (external)
        }
        // The server's source switched on, or somebody signed in: ask it.
        .task(id: serverQuestion) {
            guard await tabSettled() else { return }
            await askServer()
        }
        // Layout-shift: mirror the store into the gated snapshot, keyed on
        // the store's CONTENT version. The count missed same-size wholesale
        // replacements (stale section).
        .task(id: recommendations.contentVersion) {
            let fresh = recommendations.results
            ScrollCalm.run { recommendationItems = fresh }
        }
        .taskOnPodcastChange(recomputeExtra, performWithToken: { storeToken in
            // Hidden-but-mounted: skip; the key includes isActive, so a change
            // while hidden computes when the tab becomes visible again.
            let content = "\(storeToken)-\(recomputeContent)"
            guard TabRecomputeGate.shouldCompute(isActive: isActive, content: content, lastComputed: lastComputed,
                                                 now: Date(), staleAfter: nil) else { return }
            let startedAt = Date()
            guard let sections = await computeSections() else { return }
            // The measurement logs what the row SHOWS (the capped preview),
            // not the whole set the section computed.
            Self.logRecentShows(Array(sections.recentShows.prefix(Self.recentShowsPreviewCap)), surface: "recent")
            let latest = SharedRows.newEpisodeIds()
                .compactMap { router.item($0) }
            let coListenedShows = CoListenedShows.current()
            let coListened = CoListenedShows.rowItems(of: coListenedShows)
            let premium = PremiumShows.pick(allShows, index: subs.lockIndex)
            let initialFill = !sectionsReady
            let apply: @MainActor () -> Void = {
                withAnimation(initialFill ? .easeOut(duration: 0.25) : nil) {
                    nextUp = sections.nextUp
                    allRecentShows = sections.recentShows
                    folderCounts = PodcastFolderCounts(sections)
                    mirroredShows = sections.mirroredShows
                    downloaded = sections.downloaded
                    latestItems = latest
                    coListenedItems = coListened
                    coListenedForGrid = coListenedShows
                    premiumShows = premium
                    sectionsReady = true
                }
            }
            // Layout-shift fix: landed background data must not reshape the
            // content mid-scroll. Non-initial updates wait for the calm gate
            // (the initial fill replaces the spinner, nothing can shift).
            if initialFill { apply() } else { ScrollCalm.run(apply) }
            if !Task.isCancelled { lastComputed = (content, startedAt) }
            // Precompute card colors → nothing happens while scrolling.
            await CoverPrewarm.run(RowPreview.cut(nextUpShown).map { router.coverURL($0.id) })
            // Load new episodes of active shows locally in the background.
            let shows = allShows
            await PodcastAutoDownload.apart { await PodcastAutoDownload.run(shows: shows) }
            // The notification switch travels; the permission does not. A
            // device that adopted the switch asks for itself, once, where
            // the setting belongs.
            await PodcastRefreshService.askForPermissionIfNeeded()
        })
    }

    /// Collect the main-actor state as one snapshot (single UserDefaults
    /// pass), then run the O(shows×episodes) computation off-main.
    private func computeSections() async -> PodcastSectionsResult? {
        let shows = allShows
        let snapshot = PodcastSections.snapshot(shows: shows)
        // The tab's show grid is a PREVIEW of the subscriptions page: in
        // the sort chosen there, unfiltered (the filter is the page's tool,
        // and a filtered preview could stand empty with no control at hand).
        return await PodcastSections.forTask(
            shows: shows, snapshot: snapshot, sort: subscriptionSort, filter: .alle
        )
    }

    /// Lets the switch of tabs come to rest before network work, which would
    /// make it stutter. False when the task ended meanwhile.
    private func tabSettled() async -> Bool {
        try? await Task.sleep(nanoseconds: 350_000_000)
        return !Task.isCancelled
    }

    /// Why a new link was not followed, nil when it was. An unread server is
    /// said by the notice every surface shares (`serverUnreadNotice`), a
    /// changed account by the notice of the subscriptions.
    static func newLinkFailure(_ tap: SubscribeTap?) -> String? {
        switch tap {
        case .failed(PodcastSubscriptions.accountChangedSentence): nil
        case .failed(let sentence), .notReached(let sentence), .alreadyHeld(let sentence): sentence
        case .setOut, .subscribed, .heldOnServer, nil: nil
        }
    }

    /// Follows the new link of a feed that is not followed yet, and says why
    /// when that did not work; the feed waits again then.
    private func followNewLink(_ link: String, insteadOf key: String) {
        guard let run = subs.replaceAdoption(feedKey: key, newURL: link) else { return }
        Task {
            let tap = await run.value
            if tap == .setOut { subs.serverUnreadNotice = true }
            newLinkFailure = Self.newLinkFailure(tap)
        }
    }

    /// What the tab asks the server under: whether it is a source, and
    /// whether its shows were read.
    private var serverQuestion: String {
        "\(AppStorageKeys.absPodcastsActive)-\(PodcastShowSources.absShowsRead())"
    }

    /// Asks the server for its shows, one question after the other: two
    /// callers at once would load everything twice. A question goes on when
    /// its page is left.
    private func askServer() async {
        let before = askingServer
        let own = Task {
            await before?.value
            let question = serverQuestion
            await absPodcast.refreshIfStale()
            askedServer = question
        }
        askingServer = own
        await own.value
    }

    private func askServerAgain() async {
        let question = serverQuestion
        askedServer = nil
        await absPodcast.refresh()
        askedServer = question
    }

    // MARK: - Up Next (large cards, one per show)

    /// The row without the manually hidden entries. Read at render
    /// time (the marker store is cheap) so hiding takes effect at once.
    private var nextUpShown: [LibraryItem] { SharedRows.notHidden(nextUp) }

    @ViewBuilder
    private var nextUpSection: some View {
        if !nextUpShown.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
RowHeading(title: "Keep Listening", font: .title2,
                           total: nextUpShown.count,
                           shown: RowPreview.cut(nextUpShown).count,
                           destination: PodcastRoute.nextUpAll)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        // Preview cap for every row of this tab.
                        // Hidden entries are gone from this row too.
                        ForEach(RowPreview.cut(nextUpShown)) { item in
                            PodcastFeaturedCard(item: item, playerCoordinator: playerCoordinator)
                        }
                    }
                    .padding(.horizontal)
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }

    // MARK: - Recommended (external popularity, below the cards)

    /// The radio-play catalogue gets its entry HERE, not only in
    /// the search deck. Search is a place you go knowing what you want, a
    /// catalogue is a place you browse. Form question answered by symmetry:
    /// the audiobook tab already carries its catalogue as a LINKED SECTION
    /// HEADING with a tile row (`freeAudiobooksSection`), and this tab uses
    /// the same heading+row idiom for Recommended/Downloaded. So the same
    /// shape here, no new idiom. The search tile stays as the second entrance
    /// to the SAME page (NetworkServices pattern, no duplicate surface); a
    /// third entrance on Home would be one too many.
    ///
    /// The master switch gates it: no door into an empty room.
    /// The podcast tab's entry previews the FEED sources of the merged page
    /// (they land here as subscriptions). The audiobooks tab previews the
    /// catalog sources.
    ///
    /// The disjointness is a construction: the surface names its lanes
    /// (`CatalogMix.Surface.podcasts` carries feeds only), and a fence holds
    /// it at the TILES. The older test on the source enum proves a different
    /// sentence: it splits the ENUM, not the row.
    @ViewBuilder
    private var hoerspieleSection: some View {
        // The tile row, in its mixed form: radio-play feeds + catalog titles
        // interleaved, heading = entry chevron onto the area page (the old
        // heading-only form dissolves into it). isActive stays as belt for
        // the mounted-but-hidden case.
        if radioPlaysRowVisible && isActive {
            VStack(alignment: .leading, spacing: 10) {
                RowHeading.entry("Radio Plays to Subscribe",
                                 destination: FreeAudiobooksRoute.area)
                    .accessibilityIdentifier("free-catalog-entry-podcasts")
                CatalogMixRow(tiles: hoerspieleMixTiles,
                              playerCoordinator: playerCoordinator)
            }
            .task { await freeCatalogStore.ensureSourcesLoaded() }
        }
    }

    /// The podcast tab shows what lands here as a SUBSCRIPTION. The
    /// curated radio-play feeds. No catalog tile: those are whole works with
    /// a listening position and live in the audiobooks tab.
    private var hoerspieleMixTiles: [CatalogMix.Tile] {
        CatalogMix.tiles(for: .podcasts, rows: freeCatalogStore.sourceRows)
    }

    /// The tab's own stock (`TabBrowse.hasStock`): a subscription, or an
    /// Audiobookshelf podcast library.
    private var hasPodcastStock: Bool {
        TabBrowse.hasStock(for: .podcasts, absSignedIn: absSignedIn, musicServer: false,
                           absPodcasts: AppStorageKeys.absPodcastsActive, podcastShows: allShows.count)
    }

    /// The podcast sections of the Browse page under one heading.
    @ViewBuilder
    private var catalogSections: some View {
        if (recommendedRowVisible && !recommendationItems.isEmpty) || (radioPlaysRowVisible && isActive) {
            OpenCatalogsHeading()
        }
        if recommendedRowVisible { recommendationsSection }
        hoerspieleSection
    }

    /// The podcast lanes of the Browse page as one row: the recommendations
    /// and the feeds of public broadcasters and independent studios. The
    /// charts load on their page only and stay off the row.
    @ViewBuilder
    private var browseRow: some View {
        let languages = SuggestionLanguages.current()
        let tiles = BrowsePage.rowTiles(in: .podcasts) { section in
            switch section {
            case .recommendations:
                recommendedRowVisible ? recommendationItems.map(BrowseTile.recommendation) : []
            case .publicFeeds:
                radioPlaysRowVisible
                    ? OERRLiveStore.feeds(for: .oerr, languages: languages).map { BrowseTile.catalog(.feed($0)) } : []
            case .independentFeeds:
                radioPlaysRowVisible
                    ? OERRLiveStore.feeds(for: .independents, languages: languages).map { BrowseTile.catalog(.feed($0)) } : []
            default: []
            }
        }
        if isActive, !tiles.isEmpty {
            BrowseRow(tiles: tiles,
                      reason: { PodcastRecommendationsStore.reasonLine(recommendations.reason(for: $0)) },
                      playerCoordinator: playerCoordinator, area: .podcasts)
        }
    }


    @ViewBuilder
    private var recommendationsSection: some View {
        // Layout-shift: renders from the GATED snapshot, not the live store.
        // Drawn live, the section (2nd from top) would insert whole when the
        // external fetch lands and push everything below it down.
        if !recommendationItems.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
RowHeading(title: "Recommended",
                           total: recommendationItems.count,
                           shown: RowPreview.cut(recommendationItems).count,
                           destination: PodcastRoute.recommendations)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(RowPreview.cut(recommendationItems)) { r in
                            recommendationTile(r)
                                // Screen-relative slots + peek instead of
                                // the fixed 126 pt.
                                .cardRowSlot()
                        }
                    }
                    .padding(.horizontal)
                }
                .rowReachesUnderSideColumn()
            }
        }
    }

    /// The SAME tile as Home's Discover row (RecommendationTile). Tap
    /// opens the temporary show preview, corner control subscribes.
    private func recommendationTile(_ r: PodcastSearchResult) -> some View {
        // The tab row carries the SAME reason line as Home. No
        // surface stays silent.
        RecommendationTile(result: r,
                           subtitle: PodcastRecommendationsStore.reasonLine(recommendations.reason(for: r)))
            .recommendationHideMenu(r)
    }

    // MARK: - Latest episodes (the SHARED grid, identical on Home)

    /// The folders of shows, with the new episodes of each show as the
    /// subscription grid counts them; it stands once there is a show to
    /// put in one or a folder.
    @ViewBuilder
    private var foldersSection: some View {
        if !folderCounts.new.isEmpty || !SharedRows.playlists(at: .podcasts).isEmpty {
            PodcastFolderRow(newCounts: folderCounts.new, newest: folderCounts.newest, unplayed: folderCounts.unplayed,
                             subscriptions: subs.shows,
                             playerCoordinator: playerCoordinator)
        }
    }

    /// The podcast lists that stay lists (episodes of the own
    /// Audiobookshelf, a mixed list, a rescued version), in the one name
    /// list, only when there is one; under the subscriptions.
    private var playlistsSection: some View {
        PlaylistHomeSection(home: .podcasts, playerCoordinator: playerCoordinator)
    }

    @ViewBuilder
    private var latestEpisodesSection: some View {
        if !latestItems.isEmpty {
            LatestEpisodesGrid(items: latestItems, playerCoordinator: playerCoordinator, coListened: coListenedForGrid)
        }
    }

    /// Every show heard through without a subscription inside the
    /// window, the most recently heard first. The same grid, tile, capsule
    /// and menu as Latest Episodes; no page of its own, the row is the stock.
    @ViewBuilder
    private var coListenedSection: some View {
        if !coListenedItems.isEmpty {
            LatestEpisodesGrid(items: coListenedItems, playerCoordinator: playerCoordinator, coListened: coListenedForGrid,
                               title: "Co-listened", destination: nil, showMoreId: "colistened-show-more")
        }
    }

    // MARK: - Recently updated (show grid, 2 columns)

    @ViewBuilder
    private var recentlyUpdatedSection: some View {
        // A PREVIEW now. 6 tiles, newest first, unfiltered; the full
        // subscription grid (and the sort/filter control with it) lives on
        // the page behind the counted chevron. The count rule shows the total
        // ("Subscriptions · 27 ›"); with ≤ 6 shows the chevron falls away
        // by pure counting. The zero-hits trap dies with the filter's move:
        // the preview is unfiltered, and the page. Where the filter lives.
        // Always shows its own way back out.
        if !recentShows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                RowHeading(title: "Subscriptions",
                           total: recentShows.count,
                           shown: recentShowsPreview.count,
                           showsTotal: true,
                           destination: PodcastRoute.subscriptions)
                // Adaptive columns instead of a fixed pair. On iPads the
                // two flexible columns blew the tiles up to ~500pt covers.
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 160, maximum: 240), spacing: 14)],
                    alignment: .leading, spacing: 18
                ) {
                    ForEach(recentShowsPreview) { info in
                        NavigationLink(value: PodcastRoute.show(feedURL: info.show.feedURL)) {
                            RecentShowTile(info: info, lock: subs.lock(feedURL: info.show.feedURL))
                        }
                        .buttonStyle(.plain)
                        .podcastShowMenu(info.show)
                    }
                }
                .padding(.horizontal)
                // The line under the grid leads to the same page as the
                // chevron above, as under the audiobook tab's grid: who
                // scrolled down does not scroll back up to go on.
                ShowAllRow(total: recentShows.count,
                           hasMore: recentShows.count > recentShowsPreview.count,
                           destination: PodcastRoute.subscriptions,
                           accessibilityId: "subscriptions-show-all")
            }
        }
    }

    /// Preview cut: six tiles, three rows of two on a phone, so the
    /// folders and what follows stay within reach.
    static let recentShowsPreviewCap = 6
    private var recentShowsPreview: [RecentShowInfo] {
        Array(recentShows.prefix(Self.recentShowsPreviewCap))
    }

    /// Measurement at the grid, beside its two callers (the section rule
    /// keeps no logger): one line per show with both counts the
    /// tile can show, and the stored mode as raw text. A tile without a
    /// number has three possible causes (both counts zero, the mode is
    /// off, the tile was not rebuilt), and only this line tells them apart.
    nonisolated fileprivate static func logRecentShows(_ infos: [RecentShowInfo], surface: String) {
        let mode = AppStorageKeys.string(PodcastTileCount.storageKey) ?? "nil"
        Logger.library.notice("TILES surface=\(surface, privacy: .public) mode=\(mode, privacy: .public) shows=\(infos.count) withUnplayed=\(infos.filter { $0.unplayedCount > 0 }.count) episodes=\(infos.reduce(0) { $0 + $1.show.episodes.count })")
        for info in infos {
            // The title is listening behaviour and stays private in the
            // persistent log; the numbers are the measurement.
            Logger.library.notice("TILE show=\(info.show.title.prefix(24), privacy: .private) episodes=\(info.show.episodes.count) unplayed=\(info.unplayedCount) new=\(info.newCount)")
        }
    }


    // MARK: - Pinchflat group

    /// The mirrored group is a NORMAL tile row after the blueprint.
    /// Show tiles (same tile as the subscription surfaces), RowPreview cap,
    /// counted chevron onto the group page (full grid). Tap = show page like
    /// any subscription; hiding is the context menu on tile + grid cell. NO
    /// per-tile origin capsule in here. The heading already says it.
    /// Row title: neutral placeholder from the server name. The final name
    /// is a device-loop decision, the string stays swappable.
    @ViewBuilder
    private var pinchflatGroupSection: some View {
        if !mirroredShows.isEmpty, let host = PinchflatClient.serverURL?.host {
            VStack(alignment: .leading, spacing: 12) {
                RowHeading(title: "", verbatimTitle: host,
                           total: mirroredShows.count,
                           shown: RowPreview.cut(mirroredShows).count,
                           destination: PodcastRoute.pinchflatGroup)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(RowPreview.cut(mirroredShows)) { info in
                            NavigationLink(value: PodcastRoute.show(feedURL: info.show.feedURL)) {
                                RecentShowTile(info: info, lock: subs.lock(feedURL: info.show.feedURL))
                            }
                            .buttonStyle(.plain)
                            .cardRowSlot(spacing: 14)
                            .contextMenu {
                                PinchflatHideButton(show: info.show)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                .rowReachesUnderSideColumn()
            }
        }
    }

    // MARK: - Not followed yet (feeds from the account this device could not follow)

    /// Feeds the other device follows that failed here: a login missing,
    /// the feed gone, a timeout. Visible with the reason instead of failing
    /// silently: address, a retry (or the login form), and a way to drop
    /// the feed from the account.
    @ViewBuilder
    private var needsSignInSection: some View {
        // A dismissed placeholder stays out of sight (the marker keeps the
        // adoption quiet until a newer statement arrives).
        let pending = subs.feedsNotFollowed
            .filter { $0.value.reason != .dismissed }
            .sorted { $0.value.feedURL < $1.value.feedURL }
        if !pending.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label("Not followed yet", systemImage: "exclamationmark.arrow.circlepath")
                    .font(.title3).bold().padding(.horizontal)
                Text("These shows arrived from your other device but could not be followed here yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                ForEach(pending, id: \.key) { entry in
                    NotFollowedRow(
                        feedKey: entry.key, entry: entry.value,
                        onNewLink: {
                            newLinkText = ""
                            newLinkTarget = entry.key
                        },
                        onSignIn: {
                            signInTarget = PodcastSubscriptions.placeholderShow(feedKey: entry.key,
                                                                                feedURL: entry.value.feedURL)
                        },
                        onRetry: { subs.retryAdoption(feedKey: entry.key) },
                        onDismiss: { subs.removeNotFollowed(feedKey: entry.key) },
                        onAllow: { consentKey = entry.key; consentAddress = entry.value.feedURL })
                    .padding(.horizontal)
                }
            }
            .accessibilityIdentifier("podcast-needs-signin")
        }
    }

    // MARK: - Premium (private/paid feeds)

    /// The ONE premium test lives in PodcastSubscriptions (credentials OR
    /// token-URL class OR known members-only host).
    @ViewBuilder
    private var premiumSection: some View {
        let shows = PremiumShows.row(premiumShows, folded: premiumFolded)
        if !shows.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                // Every row has a page; the chevron is
                // pure COUNTING (total > shown). Page stays even when nobody
                // can reach it today, because other people's libraries are
                // bigger. Ad-hoc heading (not RowHeading): the lock icon is a
                // third variant. The moment RowHeading grows one more, it
                // becomes the enum noted, and this call site
                // folds in.
                if shows.count > RowPreview.cut(shows).count {
                    NavigationLink(value: PodcastRoute.premium) {
                        HStack(spacing: 6) {
                            Label("Premium", systemImage: "lock.fill")
                                .font(.title3).bold()
                            Image(systemName: "chevron.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                } else {
                    Label("Premium", systemImage: "lock.fill")
                        .font(.title3).bold().padding(.horizontal)
                }
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(RowPreview.cut(shows)) { show in
                            NavigationLink(value: PodcastRoute.show(feedURL: show.feedURL)) {
                                ShowTile(show: show, lock: subs.lock(feedURL: show.feedURL))
                            }
                            .buttonStyle(.plain)
                            .podcastShowMenu(show)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    // MARK: - Downloaded (3 rows, horizontally scrollable)

    /// Entry to the listen history. It lives WHERE podcasts live (a
    /// library fact, not a setting). Last row of the tab.
    private var historyRow: some View {
        ListeningHistoryRow(route: PodcastRoute.history, accessibilityId: "podcast-history-row")
    }

    @ViewBuilder
    private var downloadedShelf: some View {
        if !downloaded.isEmpty {
            // A few rows; the heading leads to the page with all of them,
            // the one way to see more (no expanding in place).
            let limit = horizontalSizeClass == .regular ? 6 : 3
            let shown = Array(downloaded.prefix(limit))
            VStack(alignment: .leading, spacing: 8) {
RowHeading(title: "Downloads list",
                           total: downloaded.count,
                           shown: shown.count,
                           destination: PodcastRoute.downloadsAll)
                let mirrored = subs.mirroredEpisodeGuids()
                LazyVStack(spacing: 0) {
                    ForEach(shown) { item in
                        PodcastEpisodeRow(item: item, playerCoordinator: playerCoordinator,
                                          showsOriginCapsule: mirrored.contains(item.id),
                                          facts: .of(item.id, in: subs))
                    }
                }
            }
        }
    }
}


/// Front 2 fix 2: THE one observer of the podcast tab's noisy recompute inputs
/// (the MediaAvailabilityScope idea lifted to the tab level). It
/// listens to the stores' objectWillChange, recomputes the coarse token on the
/// next runloop turn (values settled) and republishes ONLY when the token
/// actually changed. A download progress tick or playback save no longer
/// re-renders the whole tab.
@MainActor
final class PodcastsRecomputeScope: ObservableObject {
    static let shared = PodcastsRecomputeScope()

    @Published private(set) var token: String = ""
    private var cancellables: Set<AnyCancellable> = []
    #if DEBUG
    /// For a witness: how many times the sink recomputed the token, so it
    /// reads "the token stood" after a recompute, not after a time.
    private(set) var recomputes = 0
    #endif

    init() {
        // Held: the sink runs off the run loop and not in the caller's task.
        let subs = PodcastSubscriptions.shared
        token = Self.compute(subs)
        Publishers.MergeMany(
            subs.objectWillChange.eraseToAnyPublisher(),
            PodcastProgressStore.shared.objectWillChange.eraseToAnyPublisher(),
            // The token reads only which items are downloaded, so the stock
            // is the notifier; a progress step does not recompute the tab.
            DownloadManager.stock.objectWillChange.eraseToAnyPublisher(),
            ABSPodcastProvider.shared.objectWillChange.eraseToAnyPublisher(),
            // The one seam every listening row hangs on: a local start, a
            // takeover, an adoption move the token like a finish does.
            ListeningRevision.shared.objectWillChange.eraseToAnyPublisher()
        )
        // objectWillChange fires BEFORE the mutation. Hop to the next runloop
        // turn so the token reads settled values.
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            guard let self else { return }
            #if DEBUG
            self.recomputes += 1
            #endif
            let fresh = Self.compute(subs)
            if fresh != self.token { self.token = fresh }
        }
        .store(in: &cancellables)
    }

    /// The token as the stores stand now; internal so a witness compares
    /// the scope's token with it.
    static func compute() -> String { compute(PodcastSubscriptions.shared) }

    private static func compute(_ subs: PodcastSubscriptions) -> String {
        token(feedURLs: subs.shows.map(\.feedURL),
              downloadedIds: DownloadManager.shared.downloadedItemIds,
              counters: ["\(PodcastProgressStore.shared.changeToken)", "\(ABSPodcastProvider.shared.changeToken)", "\(ListeningRevision.shared.value)"])
    }

    /// The token from its inputs. Content identity instead of counts: a
    /// swapped subscription or download at equal count must recompute.
    nonisolated static func token(feedURLs: [String], downloadedIds: Set<String>,
                                  counters: [String]) -> String {
        ([String(ContentToken.of(feedURLs)), String(ContentToken.of(downloadedIds))] + counters)
            .joined(separator: "-")
    }

    /// The id a podcast page keys its computation on: the token plus what
    /// only that page knows (its sort and filter, its visibility).
    nonisolated static func taskID(token: String, extra: String) -> String {
        "\(token)-\(extra)"
    }
}

extension View {
    /// Runs `action` when the view appears and again whenever the podcast
    /// recompute token or `extra` changes. The ONE way a podcast page keys a
    /// computation on subscriptions, downloads and progress: a page that
    /// keyed on the number of shows stayed stale when a download finished,
    /// and its "only with downloads" filter showed yesterday's grid.
    func taskOnPodcastChange(_ extra: String = "",
                             perform action: @escaping @MainActor () async -> Void) -> some View {
        modifier(PodcastRecomputeTask(extra: extra, action: { _ in await action() }))
    }

    /// The same, handing the action the store's token the task ran for, so
    /// a gate can compare what it computed without reaching the scope.
    func taskOnPodcastChange(_ extra: String = "",
                             performWithToken action: @escaping @MainActor (String) async -> Void) -> some View {
        modifier(PodcastRecomputeTask(extra: extra, action: action))
    }
}

/// The observer behind `taskOnPodcastChange`. The scope republishes only when
/// its token changed, so this re-runs rarely, and it never re-runs the page.
private struct PodcastRecomputeTask: ViewModifier {
    @ObservedObject private var scope = PodcastsRecomputeScope.shared
    let extra: String
    let action: @MainActor (String) async -> Void

    func body(content: Content) -> some View {
        content.task(id: PodcastsRecomputeScope.taskID(token: scope.token, extra: extra)) {
            await action(scope.token)
        }
    }
}


/// The premium shows as a browsable GRID. The row's page.
/// Blueprint "recently added". The target form for tile rows:
/// heading with chevron -> the full grid. Management stays separate.
struct PremiumShowsPage: View {
    @ObservedObject var playerCoordinator: PlayerCoordinator
    @ObservedObject private var subs = PodcastSubscriptions.shared
    /// The shows of the row, by its rule: of a source that is on, not
    /// archived, each once.
    @State private var shows: [PodcastShow] = []

    private let columns = [GridItem(.adaptive(minimum: 160, maximum: 240), spacing: 14)]

    var body: some View {
        ScrollView {
            CoverGrid(columns: columns) {
                ForEach(shows) { show in
                    NavigationLink(value: PodcastRoute.show(feedURL: show.feedURL)) {
                        ShowTile(show: show, lock: subs.lock(feedURL: show.feedURL))
                    }
                    .buttonStyle(.plain)
                    .podcastShowMenu(show)
                }
            }
            .padding(.horizontal)
        }
        .navigationTitle(Text("Premium"))
        .navigationBarTitleDisplayMode(.inline)
        .bottomBarClearance()
        .taskOnPodcastChange(subs.lockIndex.contentKey) {
            shows = PremiumShows.pick(PodcastShowSources.active(), index: subs.lockIndex)
        }
    }
}


/// The continue row's full page: a grid whose tiles PLAY on a tap, like the
/// row, with the progress on the tile.
struct PodcastContinuePage: View {
    @Environment(\.itemRouter) private var router
    @ObservedObject var playerCoordinator: PlayerCoordinator
    @State private var items: [LibraryItem] = []
    /// A title hidden here leaves the page at once, like the tab's row.
    @State private var hiddenRevision = 0

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 16, alignment: .top)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                ForEach(items) { item in
                    MediaTile(title: item.title,
                              subtitle: item.author,
                              coverURL: router.coverURL(item.id),
                              placeholderSystemImage: "waveform.and.mic",
                              lock: PodcastSubscriptions.shared.lock(feedURL: PodcastShowSources.show(forEpisodeId: item.id)?.feedURL ?? ""),
                              // The episode card's status line, as in the row.
                              meta: CardStatusLine.episodeText(item),
                              onTap: { Task { await playerCoordinator.open(item: item) } })
                        .podcastEpisodeMenu(item: item, playerCoordinator: playerCoordinator,
                                            showsContinueHide: true)
                }
            }
            .padding(.horizontal)
            .bottomBarClearance()
        }
        .navigationTitle(Text("Continue"))
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(NotificationCenter.default.publisher(for: .continueHiddenChanged)) { _ in
            hiddenRevision += 1
        }
        .taskOnPodcastChange("\(hiddenRevision)") {
            let shows = PodcastAutoContinue.allShows()
            let snapshot = PodcastSections.snapshot(shows: shows)
            guard let sections = await PodcastSections.forTask(shows: shows, snapshot: snapshot) else { return }
            items = SharedRows.notHidden(sections.nextUp)
        }
    }
}

/// The FULL recommendation pool. One page for Home's Discover and the
/// podcast tab's Recommended: a tap opens the show preview, subscribing
/// lives there.
struct RecommendationsPage: View {
    @ObservedObject private var recommendations = PodcastRecommendationsStore.shared
    @ObservedObject private var subs = PodcastSubscriptions.shared

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 16, alignment: .top)]

    private var pool: [PodcastSearchResult] {
        PodcastShowSources.excludingOwned(recommendations.results)
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                ForEach(pool) { result in
                    RecommendationTile(result: result,
                                       subtitle: PodcastRecommendationsStore.reasonLine(recommendations.reason(for: result)))
                        .recommendationHideMenu(result)
                }
            }
            .padding(.horizontal)
            .bottomBarClearance()
        }
        .navigationTitle(Text("Recommended"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await recommendations.refreshIfNeeded() }
    }
}


/// The FULL newest-per-show grid (the 2/6-row expansion on the tab
/// is a preview, not a page). A tap plays, like the row.
struct LatestEpisodesPage: View {
    @Environment(\.itemRouter) private var router
    @ObservedObject var playerCoordinator: PlayerCoordinator
    @State private var items: [LibraryItem] = []
    @State private var coListened: [CoListened.Show] = []
    /// A hidden co-listened show leaves this page at once, like the tab
    /// and Home: the page recomputes on the same notification.
    @State private var hiddenRevision = 0

    var body: some View {
        ScrollView {
            LatestEpisodesGrid(items: items, playerCoordinator: playerCoordinator, coListened: coListened,
                               alwaysExpanded: true)
                .bottomBarClearance()
        }
        .navigationTitle(Text("Latest Episodes"))
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(NotificationCenter.default.publisher(for: .coListenedChanged)) { _ in
            hiddenRevision += 1
        }
        .taskOnPodcastChange("\(hiddenRevision)") {
            let shows = PodcastAutoContinue.allShows() + CoListenedShows.shows()
            let ids = PodcastSections.newestPerShow(shows: shows, limit: 200)
            items = ids.compactMap { router.item($0) }
            coListened = CoListenedShows.current()
        }
    }
}

/// Every downloaded episode as a full list. The tab's shelf shows
/// a capped, expandable cut. An episode row plays.
struct PodcastDownloadsPage: View {
    @Environment(\.itemRouter) private var router
    @ObservedObject var playerCoordinator: PlayerCoordinator
    private let downloadManager = DownloadManager.shared
    @ObservedObject private var downloadStock = DownloadManager.stock
    @ObservedObject private var subs = PodcastSubscriptions.shared

    private var items: [LibraryItem] {
        SharedRows.podcastDownloads(item: router.item, isDownloaded: downloadManager.isDownloaded(itemId:))
    }

    var body: some View {
        // Membership once per render (cell-cost rule).
        let mirrored = subs.mirroredEpisodeGuids()
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(items) { item in
                    PodcastEpisodeRow(item: item, playerCoordinator: playerCoordinator,
                                      showsOriginCapsule: mirrored.contains(item.id),
                                      facts: .of(item.id, in: subs))
                }
            }
            .bottomBarClearance()
        }
        .navigationTitle(Text("Downloads list"))
        .navigationBarTitleDisplayMode(.inline)
    }
}


/// H: the charts page. One tile ROW per genre of the measured
/// hoerspielChips axis, headed by a counting chevron onto the genre grid.
/// Same chart client as the chips (no second load path); genres are
/// STRUCTURE here, not filter (the chips stay on the overview only).
struct RadioPlayChartsPage: View {
    /// The chips that answered. A chip whose fetches all failed stands in
    /// `failedChips` instead and is asked again by the next load.
    @State private var byChip: [String: [PodcastSearchResult]] = [:]
    @State private var failedChips: Set<String> = []
    @State private var loading = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: TabContentLayout.sectionSpacing) {
                Text(verbatim: "Apple Podcasts")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                ForEach(CatalogGenreAxis.hoerspielChips) { chip in
                    if let results = byChip[chip.key], !results.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            RowHeading(title: "", verbatimTitle: chip.title,
                                       total: results.count,
                                       shown: RowPreview.cut(results).count,
                                       destination: PodcastRoute.chartGenre(chip.key))
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: 12) {
                                    ForEach(RowPreview.cut(results), id: \.feedURL) { result in
                                        RecommendationTile(result: result)
                                            .cardRowSlot()
                                    }
                                }
                                .padding(.horizontal)
                            }
                            .rowReachesUnderSideColumn()
                        }
                    }
                }
                if loading && byChip.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                } else if !loading && !failedChips.isEmpty {
                    LoadFailedView(form: .line) { Task { await load() } }
                        .padding()
                }
            }
            .padding(.top, TabContentLayout.topInset)
            .bottomBarClearance()
        }
        .navigationTitle(Text("Popular Radio-Play Podcasts"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    /// Asks every chip that has not answered yet; a chip that answered is
    /// not asked again.
    private func load() async {
        let open = CatalogGenreAxis.hoerspielChips.filter { byChip[$0.key] == nil }
        guard !open.isEmpty, !loading else { return }
        #if DEBUG
        if UITestSeed.isActive { return }
        #endif
        loading = true
        defer { loading = false }
        for chip in open {
            switch await CatalogGenreAxis.chartPool(for: chip) {
            case .value(let pool):
                byChip[chip.key] = pool
                failedChips.remove(chip.key)
            case .failed:
                failedChips.insert(chip.key)
            case .cancelled:
                return
            }
        }
    }
}

/// H stage 3: ONE parameterised genre page. The full chart grid.
/// NACHSCHLAGEN (tap = show preview, subscribing lives there).
struct ChartGenrePage: View {
    let chipKey: String
    @State private var results: [PodcastSearchResult] = []
    @State private var failed = false
    @State private var loading = false

    private var chip: CatalogGenreAxis.Chip? {
        CatalogGenreAxis.hoerspielChips.first { $0.key == chipKey }
    }

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 16, alignment: .top)]

    var body: some View {
        ScrollView {
            if loading && results.isEmpty {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            } else if failed && results.isEmpty {
                LoadFailedView(form: .line) { Task { await load() } }
                    .padding(.top, 40)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                    ForEach(results, id: \.feedURL) { result in
                        RecommendationTile(result: result)
                    }
                }
                .padding(.horizontal)
                .bottomBarClearance()
            }
        }
        .navigationTitle(Text(verbatim: chip?.title ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        guard results.isEmpty, !loading, let chip else { return }
        #if DEBUG
        if UITestSeed.isActive { return }
        #endif
        loading = true
        defer { loading = false }
        switch await CatalogGenreAxis.chartPool(for: chip) {
        case .value(let pool):
            results = pool
            failed = false
        case .failed:
            failed = true
        case .cancelled:
            break
        }
    }
}


/// The full subscription grid behind the "Subscriptions" preview.
/// The sort/filter control moved here with it. The control sits on the
/// surface it acts on, with the same persisted AppStorage keys as before. The
/// zero-hits rule lives ON this page: an active filter with no match shows the
/// reason, and the control stays reachable.
struct PodcastSubscriptionsPage: View {
    @ObservedObject var playerCoordinator: PlayerCoordinator
    @ObservedObject private var subs = PodcastSubscriptions.shared
    @AppStorage(AppStorageKeys.podcastSortOption) private var podcastSort = PodcastSortOption.zuletztAktualisiert
    @AppStorage(AppStorageKeys.podcastFilterOption) private var podcastFilter = PodcastFilterOption.alle
    /// The folds change which shows stand here; observed so the page follows.
    @AppStorage(AppStorageKeys.podcastsPinchflatInSubscriptions) private var pinchflatFolded = false
    @AppStorage(AppStorageKeys.podcastsPremiumInSubscriptions) private var premiumFolded = false
    /// The folders: a show in one leaves the loose grid, at once.
    @ObservedObject private var playlistStore = MaerPlaylists.shared
    @State private var allInfos: [RecentShowInfo] = []
    /// Every show, whatever row or filter holds it back from the grid.
    @State private var everyInfos: [RecentShowInfo] = []
    @State private var computed = false
    private var infos: [RecentShowInfo] {
        RecentShowInfo.loose(allInfos, lists: playlistStore.playlists.map(\.itemIds))
    }

    private var allShows: [PodcastShow] { PodcastShowSources.active() }

    /// Whether the page says that the filter matches no show: `matched`
    /// counts what it let through, also a show that stands in a folder.
    nonisolated static func saysNoMatch(computed: Bool, matched: Int, filter: PodcastFilterOption) -> Bool {
        computed && matched == 0 && filter != .alle
    }

    /// Whether the page is empty because every show stands in a folder.
    nonisolated static func saysAllInFolders(computed: Bool, every: Int, loose: Int) -> Bool {
        computed && every > 0 && loose == 0
    }

    /// Sort AND filter named when they deviate. No heading carries the sort
    /// here (the page title is stable), so the caption names both.
    private var controlLabel: String? {
        SortIndicator.summary([
            SortIndicator.part(podcastSort.label, ifNot: podcastSort == .zuletztAktualisiert),
            SortIndicator.part(podcastFilter.label, ifNot: podcastFilter == .alle),
        ])
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Spacer(minLength: 12)
                    SectionSortControl(activeLabel: controlLabel) { sortMenu }
                        .padding(.horizontal)
                }
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 160, maximum: 240), spacing: 14)],
                    alignment: .leading, spacing: 18
                ) {
                    ForEach(infos) { info in
                        NavigationLink(value: PodcastRoute.show(feedURL: info.show.feedURL)) {
                            RecentShowTile(info: info, lock: subs.lock(feedURL: info.show.feedURL))
                        }
                        .buttonStyle(.plain)
                        .podcastShowMenu(info.show)
                    }
                }
                .padding(.horizontal)
                if Self.saysNoMatch(computed: computed, matched: allInfos.count, filter: podcastFilter) {
                    Text("No show matches this filter")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                } else if Self.saysAllInFolders(computed: computed, every: everyInfos.count,
                                                loose: RecentShowInfo.loose(everyInfos, lists: playlistStore.playlists.map(\.itemIds)).count) {
                    Text("All your podcasts are in folders.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }
            }
            .padding(.top, 12)
            .bottomBarClearance()
        }
        .navigationTitle(Text(verbatim: FilteredHead.title(
            String(localized: "Subscriptions"),
            filterLabel: SortIndicator.part(podcastFilter.label,
                                            ifNot: podcastFilter == .alle))))
        .navigationBarTitleDisplayMode(.inline)
        // Choice family: a changed sort/filter is a user statement. The
        // adoption echo re-fires this too. The equal-value guard in the note
        // keeps it from re-stamping.
        .onChange(of: podcastSort) { _, new in
            UserChoiceCloudSync.shared.noteScalar(
                key: AppStorageKeys.podcastSortOption, value: new.rawValue)
        }
        .onChange(of: podcastFilter) { _, new in
            UserChoiceCloudSync.shared.noteScalar(
                key: AppStorageKeys.podcastFilterOption, value: new.rawValue)
        }
        .taskOnPodcastChange("\(podcastSort.rawValue)-\(podcastFilter.rawValue)-\(pinchflatFolded)-\(premiumFolded)") {
            let shows = allShows
            let snapshot = PodcastSections.snapshot(shows: shows)
            guard let sections = await PodcastSections.forTask(
                shows: shows, snapshot: snapshot, sort: podcastSort, filter: podcastFilter
            ) else { return }
            allInfos = sections.recentShows
            everyInfos = sections.everyShow
            computed = true
            PodcastsView.logRecentShows(infos, surface: "all")
        }
    }

    @ViewBuilder private var sortMenu: some View {
        Picker("Sort By", selection: $podcastSort) {
            ForEach(PodcastSortOption.allCases) { option in
                Text(option.label).tag(option)
            }
        }
        Divider()
        Picker("Filter", selection: $podcastFilter) {
            ForEach(PodcastFilterOption.allCases) { option in
                Text(option.label).tag(option)
            }
        }
    }
}


/// The group page. The full mirrored-channel grid behind the row: heading →
/// full grid, no sort control, the group is server-ordered by newest. Hide =
/// context menu on the cell.
struct PinchflatGroupPage: View {
    @ObservedObject var playerCoordinator: PlayerCoordinator
    @ObservedObject private var subs = PodcastSubscriptions.shared
    @State private var infos: [RecentShowInfo] = []

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 160, maximum: 240), spacing: 14)],
                alignment: .leading, spacing: 18
            ) {
                ForEach(infos) { info in
                    NavigationLink(value: PodcastRoute.show(feedURL: info.show.feedURL)) {
                        RecentShowTile(info: info, lock: subs.lock(feedURL: info.show.feedURL))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        PinchflatHideButton(show: info.show)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, 12)
            .bottomBarClearance()
        }
        .navigationTitle(Text(verbatim: PinchflatClient.serverURL?.host ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .taskOnPodcastChange {
            let shows = subs.shows.filter { $0.origin != nil }
            let snapshot = PodcastSections.snapshot(shows: shows)
            guard let sections = await PodcastSections.forTask(shows: shows, snapshot: snapshot) else { return }
            infos = sections.mirroredShows
        }
    }
}

/// The ONE hide gesture (context menu on row tile + grid cell).
/// Opt-out that survives mirror runs; re-admitting lives in the server
/// management (source view).
struct PinchflatHideButton: View {
    let show: PodcastShow

    var body: some View {
        Button(role: .destructive) {
            PinchflatSync.hide(feedURL: show.feedURL, title: show.title)
        } label: {
            Label("Hide Channel", systemImage: "eye.slash")
        }
    }
}

extension View {
    /// "Not interested". The permanent opt-out, offered ONLY on the three
    /// recommendation surfaces (Home row, tab row, full page). Search, genre
    /// charts and links never carry it: what the user actively steers to is
    /// not a recommendation. The release path lives in
    /// the podcast settings.
    func recommendationHideMenu(_ result: PodcastSearchResult) -> some View {
        contextMenu {
            Button(role: .destructive) {
                PodcastRecommendationsStore.shared.hide(result)
            } label: {
                Label("Not interested", systemImage: "hand.thumbsdown")
            }
        }
    }
}
