// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import OSLog

/// THE page for every archive.org music area
/// (classical · netlabels · the 78 rpm genre shelves). External free catalog,
/// clearly marked as such (header line and rights notice);
/// NEVER mixed into the personal library surfaces. Popularity-sorted grid
/// (archive.org downloads), paged; tiles play directly, the context menu's
/// "Details" opens the title's page.
///
/// There is no second page of this shape. The area carries what differs
/// (query, title, note, symbol).
struct ArchiveMusicPage: View {
    @Environment(\.pushMusicRoute) private var pushRoute
    let area: ArchiveMusicArea
    @ObservedObject var playerCoordinator: PlayerCoordinator
    /// Who answers for the genre shelves; a witness hands in its own.
    var ask = CatalogShelfSource.network
    @State var items: [LibraryItem] = []
    @State private var isLoading = false
    @State var loadFailed = false
    @State private var page = 1
    @State private var reachedEnd = false
    /// The stock per shelf. The same construction as `CatalogShelfSource`:
    /// a shelf appears because the SOURCE has it.
    @State var shelfStock: [String: (items: [LibraryItem], total: Int?)] = [:]
    @State var shelvesLoaded = false
    /// Which shelves could not be ASKED, apart from the ones the source
    /// does not have.
    @State var shelfFailures: [String: String] = [:]
    @State private var shelvesLoading = false
    @ObservedObject var stockService = CatalogStockService.shared
    /// Who answers for the area's titles; a witness hands in its own.
    var clients: CatalogClients = .live
    /// The switch of the source, watched as on `FreeJamendoPage`.
    @AppStorage(ExternalSources.internetArchive.storageKey, store: AppStorageKeys.store) private var sourceIsOn = true

    private let pageSize = 30
    private let columns = CoverGridLayout.columns

    var body: some View {
        Group {
            if items.isEmpty && !sourceIsOn {
                SourceOffPage(title: Text(verbatim: area.title), systemImage: area.placeholderSystemImage)
            } else if items.isEmpty && isLoading {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            } else if items.isEmpty {
                if loadFailed {
                    LoadFailedView(form: .page(title: Text(verbatim: area.title),
                                               systemImage: area.placeholderSystemImage),
                                   sentence: "Could not load the catalog. Check your connection and try again.") {
                        Task { await loadMore(reset: true) }
                    }
                } else {
                    EmptyStateView(title: Text(verbatim: area.title), systemImage: area.placeholderSystemImage)
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        // The Classical page holds two sections, each under
                        // its heading: the Musopen recordings (the row's
                        // own heading, its own rights sentence), Gutenberg's
                        // music works (`GutenbergMusic`), then the 78s with
                        // the archive's sentences that belong to them.
                        if area.isClassicalPage {
                            MusopenRow(playerCoordinator: playerCoordinator, showsRights: true)
                                .padding(.bottom, 12)
                            GutenbergMusicRow(playerCoordinator: playerCoordinator, stockService: stockService)
                                .padding(.bottom, 12)
                            RowHeading.plain("Shellac")
                                .accessibilityIdentifier("classical-shellac-section")
                        }
                        // Clear external-catalog marking (Katalog ≠ Bibliothek).
                        Text(area.headerNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal)
                            .foldLeadingHalf()
                        ArchiveRightsNote()
                        // First visit of THIS collection fetches it and says
                        // so. The rows below come from the day store
                        // meanwhile.
                        CatalogStockNotice(state: stockService.state(area.key),
                                           collection: area.title,
                                           lastUpdated: stockService.lastUpdated(area.key),
                                           savedIsDamaged: stockService.savedIsDamaged(area.key))
                        // The same order as on the catalog pages: the
                        // popular row sits ON TOP as a tile row with a
                        // chevron, the shelves below it. Endless paging
                        // lives on the full page behind the chevron, where
                        // scrolling is the form.
                        if area.hasGenreShelves {
                            popularRow
                            ForEach(genreShelves, id: \.key) { shelf in
                                genreRow(shelf)
                            }
                            // The same rule as on the book surfaces, not a
                            // second one: the cold pass over this endpoint
                            // takes long enough to be worth saying, and a
                            // stored day means the tiles are already there.
                            if showsShelfPlaceholder {
                                ShelfPlaceholderRow(title: String(localized: "Loading genres…"))
                            }
                            if !sourceIsOn {
                                // A part of the page must not look like the whole.
                                if !shelvesLoaded { TitleProblem.sourceOffLine.padding(.horizontal) }
                            } else if ShelvesFailedLine.isShown(failed: shelfFailures.count) {
                                ShelvesFailedLine(someArrived: !genreShelves.isEmpty) { Task { await loadShelves() } }
                            }
                        } else {
                            CoverGrid(columns: columns) {
                            ForEach(items) { item in
                                // Shared catalog tile. The rights stand
                                // once at the top of the page
                                // (`ArchiveRightsNote`), not on a tile.
                                FreeCatalogBookTile(
                                    item: item,
                                    placeholderSystemImage: area.placeholderSystemImage,
                                    // Same tap convention as every other
                                    // catalogue surface: one track plays,
                                    // several open the album page. This one
                                    // still started the whole release.
                                    onTap: {
                                        Task {
                                            await CatalogTap.open(item: item,
                                                                  coordinator: playerCoordinator,
                                                                  pushMusicRoute: { pushRoute($0) })
                                        }
                                    }
                                )
                                .contextMenu {
                                    CatalogDetailsButton(itemId: item.id)
                                    CatalogQueueButtons(itemId: item.id)
                                    MusicDownloadMenuItems(itemId: item.id)
                                }
                                .onAppear {
                                    if item.id == items.last?.id { Task { await loadMore() } }
                                }
                            }
                        }
                            .padding(.horizontal)
                            if !sourceIsOn {
                                if !reachedEnd { TitleProblem.sourceOffLine.padding() }
                            } else if isLoading && !items.isEmpty {
                                ProgressView().frame(maxWidth: .infinity).padding()
                            } else if LoadFailedView.saysNextPage(failed: loadFailed, showsNothing: items.isEmpty) {
                                LoadFailedView(form: .line, sentence: "Could not load more.") { Task { await loadMore() } }
                                    .padding()
                            }
                        }
                    }
                    .padding(.top, TabContentLayout.topInset)
                    .bottomBarClearance()
                }
            }
        }
        .navigationTitle(Text(verbatim: area.pageTitle))
        // Shuffle stands in the page's one menu.
        .catalogShuffleActions {
            await CatalogShuffle.play(area: area, coordinator: playerCoordinator)
        }
        .loads(whileOn: sourceIsOn) { turnedOn in
            async let stockTask: Void = stockService.ensureStockForPage(
                surface: area.key, archiveQuery: area.query)
            async let shelvesTask: Void = loadShelves()
            if items.isEmpty {
                await loadMore(reset: true)
            } else if turnedOn, !area.hasGenreShelves {
                // The last tile's question went nowhere while the source was off.
                await loadMore()
            }
            await shelvesTask
            await stockTask
        }
    }

    /// The same shape as `CatalogSourcePage.popularRow`: a named row with a
    /// chevron, endless paging on the full page behind it.
    @ViewBuilder
    private var popularRow: some View {
        let preview = RowPreview.cut(items)
        if !preview.isEmpty {
            RowHeading.entry("Popular", destination: MusicRoute.archiveMusicPopular(area.key))
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(preview) { item in
                        FreeCatalogBookTile(
                            item: item,
                            placeholderSystemImage: area.placeholderSystemImage,
                            onTap: {
                                Task {
                                    await CatalogTap.open(item: item,
                                                          coordinator: playerCoordinator,
                                                          pushMusicRoute: { pushRoute($0) })
                                }
                            })
                        .contextMenu {
                            CatalogDetailsButton(itemId: item.id)
                            CatalogQueueButtons(itemId: item.id)
                            MusicDownloadMenuItems(itemId: item.id)
                        }
                        .cardRowSlot(spacing: 14)
                    }
                }
                .padding(.horizontal)
            }
            .rowReachesUnderSideColumn()
        }
    }

    /// A shelf appears only when the source fills it.
    /// The cold first visit says so; a stored day does not, because its
    /// tiles are already on screen and a skeleton flashing over them IS the
    /// layout shift it exists against.
    private var showsShelfPlaceholder: Bool {
        CatalogShelfSource.showsShelfPlaceholder(surface: area.key,
                                                 kept: KeptRead.placeholder(stockService.read(area.key)),
                                                 passOutstanding: area.hasGenreShelves && !shelvesLoaded && sourceIsOn,
                                                 dayIsEmpty: CatalogShelfSource.storedDay(surface: area.key).isEmpty)
    }

    private var genreShelves: [(key: String, title: String)] {
        guard area.hasGenreShelves else { return [] }
        return CatalogGenreAxis.musicShelves.filter {
            !(shelfStock[$0.key]?.items.isEmpty ?? true)
        }
    }

    private func genreRow(_ shelf: (key: String, title: String)) -> some View {
        let stock = shelfStock[shelf.key]
        let shown = stock?.items.count ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            if let total = stock?.total {
                RowHeading(title: "", verbatimTitle: shelf.title,
                           total: total, shown: shown, showsTotal: true,
                           destination: MusicRoute.archiveMusicShelf(area: area.key,
                                                                     shelf: shelf.key))
            } else {
                RowHeading(title: "", verbatimTitle: shelf.title, font: .title3,
                           variant: .entry,
                           destination: MusicRoute.archiveMusicShelf(area: area.key,
                                                                     shelf: shelf.key))
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(stock?.items ?? []) { item in
                        FreeCatalogBookTile(
                            item: item,
                            placeholderSystemImage: area.placeholderSystemImage,
                            onTap: {
                                Task {
                                    await CatalogTap.open(item: item,
                                                          coordinator: playerCoordinator,
                                                          pushMusicRoute: { pushRoute($0) })
                                }
                            })
                        .contextMenu {
                            CatalogDetailsButton(itemId: item.id)
                            CatalogQueueButtons(itemId: item.id)
                            MusicDownloadMenuItems(itemId: item.id)
                        }
                        .cardRowSlot(spacing: 14)
                    }
                }
                .padding(.horizontal)
            }
            .rowReachesUnderSideColumn()
        }
    }

    /// Ask the STOCK per shelf (the same query the full page uses), book the
    /// gate AFTER the pass, a cancellation reopens it, and a failure is an
    /// answer instead of an empty shelf.
    private func loadShelves() async {
        guard area.hasGenreShelves, !shelvesLoading,
              CatalogShelfSource.passIsDue(booked: shelvesLoaded, failed: shelfFailures.count) else { return }
        guard sourceIsOn else { return }
        shelvesLoading = true
        defer { shelvesLoading = false }
        // The line of a failed pass goes, the placeholder comes back.
        shelvesLoaded = false
        shelfFailures = [:]
        let area = area
        let ask = ask
        // The same door, the same day store and the same cap as the book
        // shelves.
        let storedDay = CatalogShelfSource.storedDay(surface: area.key)
        // The kept stock answers first where it can, read once per pass.
        let keptStock = await stockService.awaitStock(area.key)
        let keptIndex = stockService.index(area.key)
        var failures: [String: String] = [:]
        await withTaskGroup(of: (String, [ArchivePopularDoc], Int?, String?).self) { group in
            var started = 0
            for shelf in CatalogGenreAxis.musicShelves {
                let key = shelf.key
                guard !CatalogGenreAxis.musicSubjects(forShelf: key).isEmpty else { continue }
                if started >= CatalogShelfSource.shelfConcurrency {
                    for await answered in group {
                        applyMusicShelf(answered, failures: &failures)
                        break
                    }
                    started -= 1
                }
                group.addTask {
                    do {
                        let answer = try await CatalogShelfSource.musicPage(
                            area: area, shelf: key, rows: RowPreview.limit,
                            storedDay: storedDay, keptStock: keptStock,
                            keptIndex: keptIndex, ask: ask)
                        guard case .archive(let docs, let total) = answer else {
                            return (key, [], nil, nil)
                        }
                        return (key, docs, total, nil)
                    } catch {
                        return (key, [], nil, await CatalogPageFailure.sentence(for: error, at: "archive-music-shelf"))
                    }
                }
                started += 1
            }
            for await answered in group {
                applyMusicShelf(answered, failures: &failures)
            }
        }
        // The twin rule over the browse order, once, after everything has
        // arrived. This door lacked it: an album carrying two genres began
        // two rows identically, which the per-shelf salt alone cannot avoid
        // on a stock too small to rotate.
        shelfStock = CatalogRotation.twinFree(
            shelfStock, order: CatalogGenreAxis.musicShelves.map(\.key),
            previewLimit: RowPreview.limit)
        shelfFailures = failures
        if !Task.isCancelled { shelvesLoaded = true }
        Logger.library.notice("FREECAT shelves area=\(area.key, privacy: .public) filled=\(shelfStock.count) failed=\(failures.count)")
    }

    /// One answered shelf into the surface. Its own function because the cap
    /// consumes answers in TWO places: while filling up, and when draining.
    private func applyMusicShelf(_ answered: (String, [ArchivePopularDoc], Int?, String?),
                                 failures: inout [String: String]) {
        let (key, docs, total, reason) = answered
        if let reason {
            failures[key] = reason
            Logger.library.error("FREECAT shelf=\(key, privacy: .public) area=\(area.key, privacy: .public) FAILED: \(reason, privacy: .public)")
            return
        }
        let kept = CatalogShelfEntries.music(docs)
        guard !kept.isEmpty else { return }
        shelfStock[key] = (kept, total)
    }

    private func loadMore(reset: Bool = false) async {
        // Source off ⇒ no traffic even if the route is still open.
        guard sourceIsOn else { return }
        guard !isLoading, !reachedEnd || reset else { return }
        if reset { page = 1; reachedEnd = false }
        loadFailed = false
        isLoading = true
        defer { isLoading = false }
        switch await ArchiveMusicLoader.areaPage(area, rows: pageSize, page: page, using: clients) {
        case .loaded(let new, let fetched):
            if new.isEmpty { reachedEnd = true; return }
            var seen = Set(items.map(\.id))
            items += new.filter { seen.insert($0.id).inserted }
            page += 1
            if fetched < pageSize { reachedEnd = true }
        case .failed:
            loadFailed = true
        case .cancelled:
            return
        }
    }
}

/// The full page of a genre shelf. The same shape as the Jamendo shelf, and
/// the same QUERY as the preview row before it: the area query plus the
/// shelf's terms.
struct ArchiveMusicShelfPage: View {
    @Environment(\.pushMusicRoute) private var pushRoute
    let areaKey: String
    let shelfKey: String
    @ObservedObject var playerCoordinator: PlayerCoordinator
    @State var items: [LibraryItem] = []
    @State private var isLoading = false
    @State private var reachedEnd = false
    @State var loadFailed = false
    @State private var page = 1
    /// Who answers for the shelf; a witness hands in its own.
    var clients: CatalogClients = .live
    /// The switch of the source, watched as on `FreeJamendoPage`.
    @AppStorage(ExternalSources.internetArchive.storageKey, store: AppStorageKeys.store) private var sourceIsOn = true

    private let columns = CoverGridLayout.columns
    private let pageSize = 30

    private var area: ArchiveMusicArea? {
        ArchiveMusicCatalog.all.first { $0.key == areaKey }
    }
    private var title: String {
        CatalogGenreAxis.musicShelves.first { $0.key == shelfKey }?.title ?? shelfKey
    }

    var body: some View {
        ScrollView {
            CoverGrid(columns: columns) {
                ForEach(items) { item in
                    FreeCatalogBookTile(
                        item: item,
                        placeholderSystemImage: area?.placeholderSystemImage ?? "opticaldisc",
                        onTap: {
                            Task {
                                await CatalogTap.open(item: item,
                                                      coordinator: playerCoordinator,
                                                      pushMusicRoute: { pushRoute($0) })
                            }
                        })
                    .contextMenu {
                        CatalogDetailsButton(itemId: item.id)
                        CatalogQueueButtons(itemId: item.id)
                        MusicDownloadMenuItems(itemId: item.id)
                    }
                    .onAppear {
                        if item.id == items.last?.id { Task { await load() } }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, TabContentLayout.topInset)
            if !sourceIsOn {
                if items.isEmpty {
                    SourceOffPage(title: Text(verbatim: title), systemImage: "music.note").padding(.top, 40)
                } else if !reachedEnd {
                    TitleProblem.sourceOffLine.padding()
                }
            } else if isLoading {
                ProgressView().frame(maxWidth: .infinity).padding()
            } else if items.isEmpty && loadFailed {
                // A failure is not an empty shelf.
                LoadFailedView(form: .page(title: Text(verbatim: title), systemImage: "music.note"),
                               sentence: "Could not load the catalog. Check your connection and try again.") {
                    Task { await load(reset: true) }
                }
                .padding(.top, 40)
            } else if LoadFailedView.saysNextPage(failed: loadFailed, showsNothing: items.isEmpty) {
                LoadFailedView(form: .line, sentence: "Could not load more.") { Task { await load() } }
                    .padding()
            }
            Color.clear.frame(height: 1).bottomBarClearance()
        }
        .navigationTitle(Text(verbatim: title))
        .navigationBarTitleDisplayMode(.inline)
        .loads(whileOn: sourceIsOn) { turnedOn in
            // The last tile's question went nowhere while the source was off.
            if items.isEmpty { await load(reset: true) } else if turnedOn { await load() }
        }
    }

    private func load(reset: Bool = false) async {
        guard sourceIsOn else { return }
        guard !isLoading, !reachedEnd || reset else { return }
        guard let area else { reachedEnd = true; return }
        if reset { page = 1; reachedEnd = false; items = [] }
        loadFailed = false
        isLoading = true
        defer { isLoading = false }
        switch await ArchiveMusicLoader.shelfPage(area, shelfKey: shelfKey, rows: pageSize, page: page, using: clients) {
        case .loaded(let fresh, let fetched):
            if fresh.isEmpty { reachedEnd = true; return }
            var seen = Set(items.map(\.id))
            items += fresh.filter { seen.insert($0.id).inserted }
            page += 1
            if fetched < pageSize { reachedEnd = true }
        case .failed:
            loadFailed = true
        case .cancelled:
            return
        }
    }
}

/// The shellac surface. There is deliberately no undivided view over the
/// whole collection. Safety comes from the inclusion criterion, so there
/// must be no way around it. Each shelf heading is an entry chevron onto its
/// own page.
struct ShellacShelvesPage: View {
    @Environment(\.pushMusicRoute) private var pushRoute
    @ObservedObject var playerCoordinator: PlayerCoordinator
    @State var rows: [String: [LibraryItem]] = [:]
    @State var loadFailed = false
    /// Whether the pass over the shelves came to its end; a cancelled one
    /// did not.
    @State var passEnded = false
    @ObservedObject var stockService = CatalogStockService.shared
    /// Who answers for a shelf; a witness hands in its own.
    var popular: Popular = ShellacShelvesPage.ofTheDay

    typealias Popular = (ArchiveMusicArea, CatalogPage) async throws -> [ArchivePopularDoc]
    static let ofTheDay: Popular = { shelf, page in
        try await CatalogShelfSource.areaPopular(
            area: shelf, rows: 12, page: page,
            storedDay: CatalogShelfSource.storedDay(surface: shelf.key))
    }
    /// The switch of the source, watched as on `FreeJamendoPage`.
    @AppStorage(ExternalSources.internetArchive.storageKey, store: AppStorageKeys.store) private var sourceIsOn = true

    /// Ten areas IN SERIES over the same endpoint. The wait is worth saying,
    /// and a stored day says nothing because its tiles are already there.
    /// The size and the threshold are the ones the book surfaces use.
    private var showsShelfPlaceholder: Bool {
        let key = ArchiveMusicCatalog.shellacAll.key
        guard !passEnded else { return false }
        return CatalogShelfSource.showsShelfPlaceholder(surface: key,
                                                        kept: KeptRead.placeholder(stockService.read(key)),
                                                        passOutstanding: rows.isEmpty && !loadFailed,
                                                        dayIsEmpty: CatalogShelfSource.storedDay(surface: key).isEmpty)
    }

    /// Whether the popular row stands: with titles, or while it waits for
    /// them. An empty answer, a failure and a source that is off leave it
    /// out, like every shelf below it.
    nonisolated static func showsPopular(row: [LibraryItem]?, failed: Bool, passEnded: Bool) -> Bool {
        if let row { return !row.isEmpty }
        return !failed && !passEnded
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: TabContentLayout.sectionSpacing) {
                Text("Digitised 78 rpm records from the Internet Archive, separate from your own library. The recording year is the only rights information the source states.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                    .foldLeadingHalf()
                ArchiveRightsNote()
                CatalogStockNotice(
                    state: stockService.state(ArchiveMusicCatalog.shellacAll.key),
                    collection: String(localized: "Old Records"),
                    lastUpdated: stockService.lastUpdated(ArchiveMusicCatalog.shellacAll.key),
                    savedIsDamaged: stockService.savedIsDamaged(ArchiveMusicCatalog.shellacAll.key))
                // With the source off nobody was asked: no failure, no retry.
                if !sourceIsOn {
                    if rows.values.allSatisfy(\.isEmpty) {
                        SourceOffPage(title: Text("Old Records"), systemImage: "opticaldisc.fill")
                    } else if !Self.missing(in: rows).isEmpty {
                        TitleProblem.sourceOffLine.padding(.horizontal)
                    }
                }
                // A failed load says so and offers a retry. A
                // caption-only page would read as "nothing here".
                if sourceIsOn, rows.values.allSatisfy(\.isEmpty), loadFailed {
                    LoadFailedView(form: .page(title: Text("Old Records"), systemImage: "opticaldisc.fill"),
                                   sentence: "Could not load the catalog. Check your connection and try again.") {
                        Task { rows = [:]; loadFailed = false; await loadShelves() }
                    }
                }
                // A shelf that failed beside loaded ones is said too; the
                // retry asks the missing shelves only.
                if sourceIsOn, LoadFailedView.saysNextPage(failed: loadFailed, showsNothing: rows.values.allSatisfy(\.isEmpty)) {
                    LoadFailedView(form: .line, sentence: "Could not load more.") {
                        Task { await loadShelves() }
                    }
                    .padding(.horizontal)
                }
                // The same order as everywhere: the popular row on top with
                // a chevron, the nine shelves below it. The parent query has
                // the SAME basis as the shelves (georgeblood), otherwise the
                // row would be a second truth.
                let popular = rows[ArchiveMusicCatalog.shellacAll.key]
                if Self.showsPopular(row: popular, failed: loadFailed, passEnded: passEnded) {
                    VStack(alignment: .leading, spacing: 10) {
                        RowHeading.entry("Popular",
                                         destination: MusicRoute.archiveMusicPopular(
                                            ArchiveMusicCatalog.shellacAll.key))
                            .catalogShuffle(area: ArchiveMusicCatalog.shellacAll,
                                            coordinator: playerCoordinator)
                        if let popular {
                            tileRow(popular, shelf: ArchiveMusicCatalog.shellacAll)
                        } else if showsShelfPlaceholder {
                            // The bare spinner YIELDS to the placeholder instead
                            // of standing beside it. Two loading indicators on one
                            // surface would be two truths about the same wait.
                            ShelfPlaceholderRow(title: String(localized: "Popular"))
                        } else {
                            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 8)
                        }
                    }
                }
                ForEach(ArchiveMusicCatalog.shellacShelves) { shelf in
                    if let items = rows[shelf.key], !items.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            RowHeading.entry(verbatim: shelf.title,
                                             destination: MusicRoute.archiveMusic(shelf))
                                .catalogShuffle(area: shelf, coordinator: playerCoordinator)
                            tileRow(items, shelf: shelf)
                        }
                    }
                }
                // The nine shelves arrive one by one over a pass that is long
                // enough to be worth saying. Same rule, same component.
                if showsShelfPlaceholder {
                    ShelfPlaceholderRow(title: String(localized: "Loading genres…"))
                }
            }
            .padding(.top, 12)
            .bottomBarClearance()
        }
        .navigationTitle(Text("Old Records"))
        .navigationBarTitleDisplayMode(.inline)
        // The draw reaches every shelf: the union the popular row stands on.
        .catalogShuffleActions {
            await CatalogShuffle.play(area: ArchiveMusicCatalog.shellacAll, coordinator: playerCoordinator)
        }
        .loads(whileOn: sourceIsOn) { _ in
            async let stockTask: Void = stockService.ensureStockForPage(
                surface: ArchiveMusicCatalog.shellacAll.key,
                archiveQuery: ArchiveMusicCatalog.shellacAll.query)
            await loadShelves()
            await stockTask
        }
    }

    private func tileRow(_ items: [LibraryItem], shelf: ArchiveMusicArea) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(RowPreview.cut(items)) { item in
                    // For MUSIC the tap plays. On a book it leads into the
                    // detail, on a three-minute track straight into
                    // playback.
                    FreeCatalogBookTile(
                        item: item,
                        placeholderSystemImage: shelf.placeholderSystemImage,
                        onTap: {
                            Task {
                                await CatalogTap.open(item: item, coordinator: playerCoordinator,
                                                      pushMusicRoute: { pushRoute($0) })
                            }
                        })
                    .cardRowSlot(spacing: 14)
                    .contextMenu {
                        CatalogDetailsButton(itemId: item.id)
                        CatalogQueueButtons(itemId: item.id)
                        MusicDownloadMenuItems(itemId: item.id)
                    }
                }
            }
            .padding(.horizontal)
        }
    }

    /// Only the shelves still missing: one that failed, or that a cancel
    /// cut off, comes at the next visit or retry; a loaded one is not
    /// asked again. The parent query runs along. It is the popular row
    /// and shares the shelves' basis.
    nonisolated static func missing(in rows: [String: [LibraryItem]]) -> [ArchiveMusicArea] {
        ([ArchiveMusicCatalog.shellacAll] + ArchiveMusicCatalog.shellacShelves)
            .filter { rows[$0.key] == nil }
    }

    private func loadShelves() async {
        passEnded = false
        passEnded = await askShelves()
    }

    /// Asks the shelves still missing. True once there is nothing left to
    /// wait for; a cancelled pass has not come to its end.
    func askShelves() async -> Bool {
        guard sourceIsOn else { return true }
        let missing = Self.missing(in: rows)
        guard !missing.isEmpty else { return true }
        loadFailed = false
        for shelf in missing {
            do {
                // A day page of its own per surface, so the popular row does
                // not begin identically to a shelf.
                let page = CatalogPage.rotating(.init(fixedTotal: shelf.measuredTotal, day: Date(),
                                                      salt: CatalogRotation.salt(forShelf: shelf.key)))
                // Ten areas in series, once per visit. Through the day store
                // it is ten per day, and the series needs no cap.
                let docs = try await popular(shelf, page)
                Logger.library.notice("FREECAT \(shelf.key, privacy: .public) loaded=\(docs.count)")
                rows[shelf.key] = CatalogShelfEntries.music(docs)
            } catch {
                guard !error.isCancellation else { return false }
                Logger.library.error("FREECAT \(shelf.key, privacy: .public) FAILED: \(FailureReason.of(error), privacy: .public)")
                loadFailed = true
            }
        }
        // The sibling door of the genre shelves gets the same twin rule: a
        // recording tagged with two genres must not begin two rows. The
        // popular row stays outside, as on the book pages; its own salt
        // already separates it.
        rows = CatalogRotation.twinFree(
            rows, order: ArchiveMusicCatalog.shellacShelves.map(\.key),
            previewLimit: 12)
        return true
    }
}
