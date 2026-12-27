// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import OSLog

/// The ONE merged catalog page, free audiobooks and radio plays. Radio-play
/// feeds and public-domain catalogs share the surface; the split into
/// radio plays and audiobooks is not one the directories know, so the SOURCE is the
/// ordering axis (one row per source). The ACTION
/// carries the remaining distinction: feed rows subscribe, catalog tiles play.
nonisolated enum FreeAudiobooksRoute: Hashable {
    case area
    /// The endless browsing of the LibriVox popularity list. Its
    /// own page, so the overview stays an overview. Kept as an alias route:
    /// it now lands on the parameterised source page.
    case allPopular
    /// One source's full page: its finds and the axis that carries.
    case source(CatalogSource)
    /// The endless "Popular" browsing of ONE source: the
    /// overview is rows only, the scrolling lives on this page.
    case popular(CatalogSource)
    /// One shelf of a genre-carrying source. The
    /// full grid behind a genre row (shelf = FILTER over the source's stock,
    /// no second client).
    case shelf(CatalogSource, String)
    /// The SHOW PAGE of an archive.org series bundle. The class is
    /// read from the item's own collections (`ArchiveItemForm`). A tap only
    /// looks it up; the page replaces the detail sheet for this class only.
    case series(itemId: String)
    /// The OERR sub-page. One tile row per COUNTRY (empty countries
    /// do not appear).
    case oerrCountries
    /// The ONE book detail page for a catalog title. Carries the id only:
    /// a catalog id is self-describing, the session cache resolves it on
    /// demand (the queue rows follow the same rule).
    case catalogBook(itemId: String)
}

/// Push the catalog area from non-link surfaces (the search deck's
/// category tile). Same pattern as PushRadioRouteKey.
nonisolated struct PushFreeAudiobooksRouteKey: EnvironmentKey {
    static var defaultValue: KeyedAction<FreeAudiobooksRoute> { .none }
}

extension EnvironmentValues {
    var pushFreeAudiobooksRoute: KeyedAction<FreeAudiobooksRoute> {
        get { self[PushFreeAudiobooksRouteKey.self] }
        set { self[PushFreeAudiobooksRouteKey.self] = newValue }
    }
}

/// What the chart load hangs on: the chip in view and the row's switch.
nonisolated struct ChartsLoad: Hashable {
    let chip: String
    let visible: Bool

    /// Drawn and asked only while Apple's catalog is on and the row stands.
    static func stands(appleActive: Bool, rowVisible: Bool) -> Bool { appleActive && rowVisible }
}

/// The chart row of the chip in view: its shows, or why there are none.
nonisolated struct ChartsRow {
    enum Step: Equatable { case loading, failed, empty, ready }

    private(set) var shows: [PodcastSearchResult] = []
    private var failed = false
    private var chip: String?
    private var runs = PageRuns()

    var step: Step {
        if !shows.isEmpty { return .ready }
        if runs.isRunning { return .loading }
        return failed ? .failed : .empty
    }

    /// Starts a load for a chip and names it. The shows of another chip go
    /// at once, those of the same one stay until the answer.
    mutating func begin(chip: String) -> Int {
        if self.chip != chip { shows = [] }
        self.chip = chip
        failed = false
        let run = runs.reset()
        _ = runs.begin()
        return run
    }

    /// The answer of a load; one that a later load overtook changes nothing.
    mutating func take(_ answer: FetchAnswer<[PodcastSearchResult]>, run: Int) {
        guard runs.isCurrent(run) else { return }
        runs.end(run)
        switch answer {
        case .value(let pool):
            shows = pool
        case .failed:
            shows = []
            failed = true
        case .cancelled:
            return
        }
    }

    /// Nothing is asked: Apple is off or the row is hidden.
    mutating func clear() {
        runs.reset()
        shows = []
        failed = false
    }
}

struct FreeAudiobooksPage: View {
    @ObservedObject var playerCoordinator: PlayerCoordinator
    /// Serverless, the audiobooks TAB shows this page's sections as
    /// its core. Embedded, the host provides scroll and title, and there is
    /// exactly ONE version of the sections (parameterised, not copied).
    var embedded = false
    /// Re-render when the live OERR entries land (calm-gated).
    @ObservedObject private var oerrStore = OERRLiveStore.shared
    /// The load layer lives in the store. One pass, all catalog
    /// sources, one visible failure per source. The page renders dumb.
    @ObservedObject var store = FreeCatalogStore.shared
    @Environment(\.isOnline) private var isOnline
    // The radio-play charts moved here from the retired standalone page;
    // genre axis and charts stay alive. Chip-driven, so legitimate view
    // state like the sub-pages' paging.
    //
    // Why only the radio-play charts and no book charts, measured, so the
    // book row does not return in three months: the FICTION categories are
    // FORM-based (Drama 1484, SciFi 1485, Comedy Fiction 1486) and hold
    // genuine radio plays. `Books` 1482 is TOPIC-based instead: 20 of 25
    // chart entries were conversations ABOUT books rather than readings.
    // Filtering a form out of a topic category would mean guessing, and even
    // a perfect filter would leave only the five readings that
    // LibriVox, Gutenberg and archive.org cover better anyway.
    @State private var selectedChip: String = CatalogGenreAxis.hoerspielChips[0].key
    /// The chart row's own switch (`books.charts`). Hidden, Apple is not
    /// asked; shown again, the charts load for the chip in view.
    @AppStorage(AppStorageKeys.rowBooksChartsVisible) private var chartsRowVisible = true
    private var chartsStand: Bool {
        ChartsLoad.stands(appleActive: AppStorageKeys.appleCatalogEnabledValue, rowVisible: chartsRowVisible)
    }
    @State var charts = ChartsRow()
    /// Who answers for the charts of a chip; a witness hands in its own.
    var chartPool: (CatalogGenreAxis.Chip) async -> FetchAnswer<[PodcastSearchResult]> = {
        await CatalogGenreAxis.chartPool(for: $0)
    }

    private var rows: CatalogSourceLoader.SourceRows { store.sourceRows }
    private var languages: [String] { SuggestionLanguages.current() }

    // The genre-chip family moved to CatalogSourcePage. The control sits
    // on the surface it acts on, and the overview stays an overview.

    private var catalogRowsEmpty: Bool {
        rows.librivoxPopular.isEmpty && rows.archiveBooks.isEmpty
            && rows.gutenberg.isEmpty && rows.oldTimeRadio.isEmpty
    }

    var body: some View {
        if embedded {
            sectionStack
                .task { await store.ensureSourcesLoaded() }
                .task { await OERRLiveStore.shared.ensureLoaded(forLanguages: languages) }
                .task(id: ChartsLoad(chip: selectedChip, visible: chartsRowVisible)) { await loadCharts() }
                .onChange(of: isOnline) { _, connected in
                    if connected { Task { await connectionReturned() } }
                }
        } else {
            standalone
        }
    }

    private var standalone: some View {
        ScrollView {
            sectionStack
                .padding(.top, TabContentLayout.topInset)
                .bottomBarClearance()
        }
        .navigationTitle(Text("Audiobooks and Radio Plays"))
        .task { await store.ensureSourcesLoaded() }
        .task { await OERRLiveStore.shared.ensureLoaded(forLanguages: languages) }
        .task(id: ChartsLoad(chip: selectedChip, visible: chartsRowVisible)) { await loadCharts() }
        // Connection returns while the page is open: load then.
        .onChange(of: isOnline) { _, connected in
            if connected { Task { await connectionReturned() } }
        }
    }

    /// The network is back: what is missing is asked again.
    func connectionReturned() async {
        async let sources: Void = store.ensureSourcesLoaded()
        if charts.step == .failed { await loadCharts() }
        await sources
    }

    private var sectionStack: some View {
            LazyVStack(alignment: .leading, spacing: TabContentLayout.sectionSpacing) {
                // The rights bases differ per source. The capsule per title
                // says which; this line only names the FAMILIES.
                Text("From public broadcasters, independent studios and open catalogs. Separate from your own library.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                // Reihenfolge: feeds first, catalogs after.
                // The feed rows are static curation and render instantly.
                feedSection(.oerr)
                feedSection(.independents)
                if chartsStand { chartsSection }
                tileSection(.oldTimeRadio, items: rows.oldTimeRadio,
                            placeholder: "waveform.and.mic")
                librivoxSection
                tileSection(.archiveBooks, items: rows.archiveBooks)
                tileSection(.gutenberg, items: rows.gutenberg)
                if catalogRowsEmpty {
                    // Every state below ENDS. Spinner only while the
                    // pass actually runs; an empty result and a failed run
                    // each get an honest line with a way back in.
                    if store.sourcesLoading {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    } else if !isOnline {
                        Text("The catalogs need a connection.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding()
                    } else if !store.sourcesFailures.isEmpty {
                        LoadFailedView(form: .line, sentence: "The catalogs could not be loaded.") {
                            Task { await store.retrySources() }
                        }
                        .padding()
                    } else if !store.sourcesLoaded {
                        // Ran cleanly, found nothing (language filter can do
                        // this). The exact case that used to spin forever.
                        // An empty answer, no failure; the same line and pill.
                        LoadFailedView(form: .line, sentence: "Nothing found in the catalogs right now.") {
                            Task { await store.retrySources() }
                        }
                        .padding()
                    } else {
                        // Loaded, rows still riding the calm gate. Moments.
                        ProgressView().frame(maxWidth: .infinity).padding()
                    }
                }
                Text("Public-broadcast content can disappear after fixed periods. Downloads keep your copies.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
            }
    }

    /// Feed sources are TILE rows too. The list form belongs to
    /// search, the surface speaks ONE tile language. The action distinction
    /// lives in the tap convention now (tile tap = show preview;
    /// subscribing happens there). Hang risk assessed:
    /// this page is pushed, not a kept-alive tab root.
    @ViewBuilder
    private func feedSection(_ source: CatalogSource) -> some View {
        let feeds = OERRLiveStore.feeds(for: source, languages: languages)
        if !feeds.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if source == .oerr {
                    // The rule-curated row grows past the preview. The
                    // counted chevron opens the BY-COUNTRY sub-page.
                    RowHeading(title: "", verbatimTitle: source.title,
                               total: feeds.count,
                               shown: RowPreview.cut(feeds).count,
                               destination: FreeAudiobooksRoute.oerrCountries)
                    feedTileRow(Array(RowPreview.cut(feeds)))
                } else {
                    RowHeading.plain(verbatim: source.title)
                    feedTileRow(feeds)
                }
            }
        }
    }

    private func feedTileRow(_ feeds: [HoerspielCuration.Entry]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(feeds) { entry in
                    // Form meta line + CC capsule only where the feed
                    // states it.
                    RecommendationTile(result: PodcastSearchResult(curated: entry),
                        subtitle: entry.form?.label)
                        .cardRowSlot()
                }
            }
            .padding(.horizontal)
        }
        .rowReachesUnderSideColumn()
    }

    /// A catalog source: preview tile row. An EMPTY row with a recorded
    /// failure shows the reason instead of silently missing.
    @ViewBuilder
    private func tileSection(_ source: CatalogSource, items: [LibraryItem],
                             placeholder: String = "book.closed") -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                RowHeading.entry(verbatim: source.title,
                                 destination: FreeAudiobooksRoute.source(source))
                tileRow(items, placeholder: placeholder)
            }
        } else if rows.failures[source] != nil {
            // The reason itself stays in the log; the surface says what
            // happened and offers the way back.
            failureLine(source)
        }
    }

    /// The error line offers a visible way back ("unreachable" is a normal
    /// state for these sources, not a dead-end label). The sentence is for
    /// the reader; the technical reason goes to the log (it is written there
    /// already, with source and page), the rule of every failure line.
    private func failureLine(_ source: CatalogSource) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            RowHeading.plain(verbatim: source.title)
            LoadFailedView(form: .row, sentence: Text("Could not load \(source.title).")) {
                Task { await store.retrySources() }
            }
            .padding(.horizontal)
        }
    }

    // The separate "Show all" link died with the heading chevron. One
    // affordance, one target.
    @ViewBuilder
    private var librivoxSection: some View {
        tileSection(.librivox, items: rows.librivoxPopular)
    }

    private func tileRow(_ items: [LibraryItem], placeholder: String) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(RowPreview.cut(items)) { item in
                    tile(item, placeholder: placeholder)
                        .cardRowSlot(spacing: 14)
                }
            }
            .padding(.horizontal)
        }
        .rowReachesUnderSideColumn()
    }


    // ── Radio-play charts ───────────────────────────────────────────────

    private var chipRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(CatalogGenreAxis.hoerspielChips) { chip in
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { selectedChip = chip.key }
                    } label: {
                        chipLabel(chip, selected: selectedChip == chip.key)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("hoerspiele-chip-\(chip.key)")
                }
            }
            .padding(.horizontal)
        }
        .rowReachesUnderSideColumn()
    }

    private func chipLabel(_ chip: CatalogGenreAxis.Chip, selected: Bool) -> some View {
        let fill: AnyShapeStyle = selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)
        let text: Color = selected ? .white : .primary
        return Label(chip.title, systemImage: chip.systemImage)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(fill, in: Capsule())
            .foregroundStyle(text)
    }

    @ViewBuilder
    private var chartsSection: some View {
        SwitchableTileRow(
            // A failure stands in the content, which can ask again.
            state: charts.step == .loading ? .loading : (charts.step == .empty ? .empty : .ready),
            senderLine: "Apple Podcasts",
            emptyText: "Nothing in this genre right now."
        ) {
            // Same three levels as the 78s
            // row. The head means the AREA (charts overview, chevron
            // earned by the page's existence), the chips switch in place,
            // and the genre LINE below leads counted into the active
            // genre's chart page.
            RowHeading.entry("Popular Radio-Play Podcasts", destination: PodcastRoute.charts)
        } selector: {
            chipRow
            RowHeading(title: "", verbatimTitle: activeChipTitle,
                       font: .headline,
                       total: charts.shows.count,
                       shown: RowPreview.cut(charts.shows).count,
                       destination: PodcastRoute.chartGenre(selectedChip))
        } content: {
            chartsContent
        }
    }

    @ViewBuilder
    var chartsContent: some View {
        if charts.step == .failed {
            LoadFailedView(form: .row, sentence: "The charts could not be loaded. Check your connection.") {
                Task { await loadCharts() }
            }
            .padding(.horizontal)
        } else {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(RowPreview.cut(charts.shows), id: \.feedURL) { result in
                        RecommendationTile(result: result)
                            .cardRowSlot()
                    }
                }
                .padding(.horizontal)
            }
            .rowReachesUnderSideColumn()
        }
    }

    private var activeChipTitle: String {
        CatalogGenreAxis.hoerspielChips.first(where: { $0.key == selectedChip })?.title ?? ""
    }

    private func loadCharts() async {
        guard let chip = CatalogGenreAxis.hoerspielChips.first(where: { $0.key == selectedChip })
        else { return }
        #if DEBUG
        if UITestSeed.isActive { charts.clear(); return }
        #endif
        guard chartsStand else {
            // Apple off or the row hidden: the chart section falls away
            // honestly, and nothing is asked. These charts
            // have no second source (measured in the PI pre-check: overlap ~0).
            charts.clear()
            return
        }
        let run = charts.begin(chip: chip.key)
        // Subscribed shows drop out. A catalog, not a second library view.
        // A cancel (a quick change of chip) is no failure and shows none.
        let answer = await chartPool(chip)
        charts.take(answer, run: run)
    }

    private func tile(_ item: LibraryItem, placeholder: String = "book.closed") -> some View {
        CatalogItemTile(item: item, placeholderSystemImage: placeholder, playerCoordinator: playerCoordinator)
    }
}

/// The public-broadcast sub-page, one tile row per COUNTRY (the
/// scaffolding blueprint with the country as the axis; empty countries do
/// not appear. DIE REGEL). Entries come from the same live store the
/// preview row reads.
struct OERRCountriesPage: View {
    @ObservedObject private var store = OERRLiveStore.shared

    private var languages: [String] { SuggestionLanguages.current() }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: TabContentLayout.sectionSpacing) {
                let entries = store.current(forLanguages: languages)
                ForEach(OERRCuration.Country.allCases, id: \.self) { country in
                    let rows = entries.filter { $0.country == country }
                    if !rows.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            RowHeading.plain(verbatim: country.title(in: .current))
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: 12) {
                                    ForEach(rows) { entry in
                                        RecommendationTile(result: PodcastSearchResult(curated: entry))
                                            .cardRowSlot()
                                    }
                                }
                                .padding(.horizontal)
                            }
                            .rowReachesUnderSideColumn()
                        }
                    }
                }
                Text("Public-broadcast content can disappear after fixed periods. Downloads keep your copies.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
            }
            .padding(.top, 12)
            .bottomBarClearance()
        }
        .navigationTitle(Text(verbatim: CatalogSource.oerr.title))
        .navigationBarTitleDisplayMode(.inline)
        .task { await OERRLiveStore.shared.ensureLoaded(forLanguages: languages) }
    }
}
