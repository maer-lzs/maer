// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Combine
import SwiftUI
import OSLog

/// THE music sort menu, at the surfaces it orders (albums + songs) instead of
/// in the shared toolbar. The sort is server-side (`search3` order), so offline it
/// is disabled WITH a reason rather than silently doing nothing. A local sort
/// over the loaded page would be a different order under the same name.
struct MusicSortMenu: View {
    @Binding var musicSort: MusicSortOption
    @Environment(\.isOnline) private var isOnline

    var body: some View {
        Picker("Sort By", selection: $musicSort) {
            ForEach(MusicSortOption.allCases) { option in
                Text(option.label).tag(option)
            }
        }
        .disabled(!isOnline)
        if !isOnline {
            Text("Sorting needs a connection")
        }
    }
}

/// Every album of the library as a grid, through the tab's own model (staged
/// pages, sort, shuffle).
struct MusicAlbumsPage: View {
    @ObservedObject var playerCoordinator: PlayerCoordinator
    #if DEBUG
    @StateObject private var vm = MusicViewModel(source: .uitestOrLive)
    #else
    @StateObject private var vm = MusicViewModel()
    #endif
    @AppStorage(AppStorageKeys.musicSortOption) private var musicSort = MusicSortOption.nameAZ

    private let columns = CoverGridLayout.columns

    @ViewBuilder private var musicSortMenu: some View { MusicSortMenu(musicSort: $musicSort) }

    var body: some View {
        MusicPageBody(state: .of(serverMissing: vm.serverMissingHere, asked: vm.hasAsked, isEmpty: vm.albums.isEmpty,
                                 isLoading: vm.isLoading, failure: vm.errorText),
                      emptyTitle: "No music",
                      retry: { Task { await vm.reload() } }) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: TabContentLayout.sectionSpacing) {
                        // The sort sits AT the grid it orders, not in the
                        // shared tab toolbar two screens away.
                        HStack {
                            SectionSortControl(
                                activeLabel: SortIndicator.part(musicSort.label,
                                                                ifNot: musicSort == .nameAZ)
                            ) { musicSortMenu }
                            Spacer()
                            ShufflePlayButton(playerCoordinator: playerCoordinator, style: .icon) {
                                .fetched(await AppSession.shared.musicProvider.shuffleLibrarySongItems())
                            }
                            .font(.title3)
                        }
                        .padding(.horizontal)
                        CoverGrid(columns: columns) {
                            ForEach(vm.albums) { album in
                                AlbumCell(item: album, playerCoordinator: playerCoordinator)
                            }
                        }
                        .padding(.horizontal)
                        if vm.albumsIncomplete {
                            LoadFailedView(form: .line, sentence: "Could not load more.") {
                                Task { await vm.reload() }
                            }
                            .padding(.horizontal)
                        }
                    }
                    .padding(.top, TabContentLayout.topInset)
                    .bottomBarClearance()
                }
        }
        .navigationTitle(Text("Albums"))
        .task {
            vm.sort = musicSort
            await vm.loadIfNeeded()
        }
        .onMusicSourcesChange { Task { await vm.sourcesChanged() } }
        // Choice family: same key as MusicView. The double note is absorbed
        // by the equal-value guard.
        .onChange(of: musicSort) { _, newSort in
            UserChoiceCloudSync.shared.noteScalar(
                key: AppStorageKeys.musicSortOption, value: newSort.rawValue)
            Task { await vm.setSort(newSort) }
        }
    }
}

/// The song list ("Titles" entry), paged, in the order the album grid's
/// sort names. Rows play directly (single-track items, like top songs
/// on the artist page).
struct MusicSongsPage: View {
    @ObservedObject var playerCoordinator: PlayerCoordinator
    @AppStorage(AppStorageKeys.musicSortOption) private var musicSort = MusicSortOption.nameAZ
    @State private var songs: [MusicTopSong] = []
    /// How many songs the server sent so far: the next page starts there,
    /// not at the songs that stayed (`MusicPage.received`).
    @State private var received = 0
    @State private var runs = PageRuns()
    @State private var reachedEnd = false
    @State private var errorText: String?
    @State private var serverMissing = false
    @State private var wholeAt: Date?

    private let pageSize = 100

    /// The one grip on the device's music source for this page.
    private var music: MusicProvider { AppSession.shared.musicProvider }

    var body: some View {
        MusicPageBody(state: .of(serverMissing: serverMissing, asked: runs.hasStarted, isEmpty: songs.isEmpty,
                                 isLoading: runs.isRunning, failure: errorText),
                      emptyTitle: "No songs",
                      retry: { Task { await reload() } }) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        HStack {
                            SectionSortControl(
                                activeLabel: SortIndicator.part(musicSort.label,
                                                                ifNot: musicSort == .nameAZ)
                            ) { MusicSortMenu(musicSort: $musicSort) }
                            Spacer()
                        }
                        .padding(.horizontal)
                        // A list kept on the device says how old it is, so
                        // an old order is never taken for today's.
                        if let wholeAt {
                            Text("Song list complete as of \(wholeAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal)
                                .padding(.bottom, 8)
                        }
                        ForEach(songs) { entry in
                            MusicSongRow(entry: entry, playerCoordinator: playerCoordinator)
                                .onAppear {
                                    if entry.id == songs.last?.id { Task { await loadMore() } }
                                }
                        }
                        if runs.isRunning && !songs.isEmpty {
                            ProgressView().frame(maxWidth: .infinity).padding()
                        }
                        // A failed next page is said under the songs, with a
                        // way back in; with no songs it is the page's sentence.
                        if LoadFailedView.saysNextPage(failed: errorText != nil, showsNothing: songs.isEmpty) {
                            LoadFailedView(form: .line, sentence: "Could not load more.") {
                                Task { await loadMore() }
                            }
                            .padding(.horizontal)
                        }
                    }
                    .padding(.top, TabContentLayout.topInset)
                    .bottomBarClearance()
                }
        }
        .navigationTitle(Text("Songs"))
        .task { if songs.isEmpty { await loadMore() } }
        .reasksOnSourcesChange(serverMissing: $serverMissing, asked: { runs.hasStarted }, reachable: { music.isAvailable },
                               reload: { await reload() })
        // Choice family: the same key as the album grid, noted like there.
        .onChange(of: musicSort) { _, newSort in
            UserChoiceCloudSync.shared.noteScalar(
                key: AppStorageKeys.musicSortOption, value: newSort.rawValue)
            Task { await reload() }
        }
    }

    /// A new generation: a page still in flight lands in the old one and is
    /// dropped, and the first page of the new order starts right away.
    private func reload() async {
        runs.reset()
        songs = []
        received = 0
        reachedEnd = false
        errorText = nil
        await loadMore()
    }

    private func loadMore() async {
        guard !reachedEnd, let run = runs.begin() else { return }
        defer { runs.end(run) }
        let provider = music
        let offset = received
        let outcome = await MusicPageLoad.run("songs offset=\(offset)", reachable: provider.isAvailable,
                                              isCurrent: { runs.isCurrent(run) }) {
            try await provider.songPage(offset: offset, size: pageSize, sort: musicSort)
        }
        guard !outcome.isCancelled else { return }
        // A failed page keeps what is there; with nothing there the failure
        // is the page's sentence, never an empty list.
        serverMissing = outcome.isMissing
        errorText = outcome.failure
        guard let next = outcome.value else { return }
        wholeAt = provider.songListWholeAt
        if next.received == 0 { reachedEnd = true; return }
        received += next.received
        var seen = Set(songs.map(\.id))
        songs += next.filter { seen.insert($0.id).inserted }
        if next.received < pageSize { reachedEnd = true }
    }
}

/// One song row: cover, title, album line, plays on tap. Fixed vertical
/// metrics (reserved lines) per the lazy-cell convention.
struct MusicSongRow: View {
    @Environment(\.itemRouter) private var router
    let entry: MusicTopSong
    @ObservedObject var playerCoordinator: PlayerCoordinator

    var body: some View {
        Button {
            Task { await playerCoordinator.open(item: entry.item) }
        } label: {
            HStack(spacing: 12) {
                // A 44 pt cell in a list. It needs the preview rather than
                // the full image, and the warm hit even more so.
                CachedAsyncImage(url: router.coverURL(entry.item.id),
                                 useThumbnail: true) { image, pixels in
                    CoverFitting(image: image, pixelSize: pixels, backdrop: .neutral)
                } placeholder: {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.quaternary)
                        .overlay(Image(systemName: "music.note").foregroundStyle(.secondary))
                }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.item.title)
                        .lineLimit(1, reservesSpace: true)
                    HStack(spacing: 6) {
                        // The server's name with two music servers;
                        // compact, so the row keeps its height.
                        if let source = router.sourceLabel(entry.item.id) {
                            OriginCapsule(compact: true, text: source, systemImage: nil)
                        }
                        Text(entry.albumName ?? " ")
                            .font(.caption)
                            .foregroundStyle(.groundGrey)
                            .lineLimit(1, reservesSpace: true)
                    }
                }
                Spacer()
                Image(systemName: "play.circle")
                    .foregroundStyle(.groundGrey)
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Songs are queueable from the Titles page. The ONE shared
        // music item menu (play/queue/add-to-playlist).
        .musicItemMenu(item: entry.item, playerCoordinator: playerCoordinator)
    }
}

/// Locally downloaded music ("Downloads" entry): every downloaded item the
/// music provider owns, as album cells. Reads the download registry live.
struct MusicDownloadedPage: View {
    @ObservedObject var playerCoordinator: PlayerCoordinator
    private let downloadManager = DownloadManager.shared
    @ObservedObject private var downloadStock = DownloadManager.stock

    private let columns = CoverGridLayout.columns

    private var items: [LibraryItem] {
        SharedRows.musicDownloads(downloadManager.downloadedItemIds, source: AppSession.shared.musicProvider(for:))
    }

    var body: some View {
        Group {
            if items.isEmpty {
                EmptyStateView("No downloaded music", systemImage: "arrow.down.circle",
                               description: Text("Albums and playlists you download appear here for offline listening."))
            } else {
                ScrollView {
                    CoverGrid(columns: columns) {
                        ForEach(items) { item in
                            AlbumCell(item: item, playerCoordinator: playerCoordinator)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.top, TabContentLayout.topInset)
                    .bottomBarClearance()
                }
            }
        }
        .navigationTitle(Text("Downloads list"))
    }
}

/// The genre page behind the "Genres" browse entry. The SEARCH deck's
/// chip grid (shared `CategoryTile`, one chip idiom), fed from the
/// server's genre list (Subsonic getGenres with counters; Jellyfin without.
/// Then the count numeral hides and the order is alphabetical, both via the
/// pure `MusicGenrePresentation`). Curated SF glyphs, `music.note` fallback.
struct MusicGenresPage: View {
    @Environment(\.pushMusicRoute) private var pushRoute
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var genres: [MusicGenre] = []
    @State private var isLoading = true
    @State private var runs = PageRuns()
    @State private var failure: String?
    @State private var serverMissing = false

    /// The one grip on the device's music source for this page.
    private var music: MusicProvider { AppSession.shared.musicProvider }

    var body: some View {
        // Rule 3: a failed load is distinguishable from "none".
        MusicPageBody(state: .of(serverMissing: serverMissing, asked: runs.hasStarted, isEmpty: genres.isEmpty,
                                 isLoading: isLoading, failure: failure),
                      emptyTitle: "No genres",
                      retry: { Task { await load() } }) {
                ScrollView {
                    LazyVGrid(columns: CategoryDeckGrid.columns(for: typeSize), spacing: 12) {
                        ForEach(genres) { genre in
                            CategoryTile(title: genre.name,
                                         systemImage: MusicGenreGlyphs.symbol(for: genre.name),
                                         count: genre.albumCount ?? genre.songCount,
                                         accessibilityId: "genre-tile-\(genre.name)") {
                                pushRoute(.genre(genre))
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, TabContentLayout.topInset)
                    .bottomBarClearance()
                }
        }
        .navigationTitle(Text("Genres"))
        .task { if genres.isEmpty { await load() } }
        .reasksOnSourcesChange(serverMissing: $serverMissing, asked: { runs.hasStarted }, reachable: { music.isAvailable },
                               reload: { await load() })
    }

    /// Every call is a new generation: the newest load wins.
    private func load() async {
        let run = runs.reset()
        isLoading = true
        defer { if runs.isCurrent(run) { isLoading = false } }
        let provider = music
        let outcome = await MusicPageLoad.run("genres", reachable: provider.isAvailable,
                                              isCurrent: { runs.isCurrent(run) }) {
            try await provider.genres()
        }
        guard !outcome.isCancelled else { return }
        serverMissing = outcome.isMissing
        failure = outcome.failure
        if let loaded = outcome.value { genres = MusicGenrePresentation.presented(loaded) }
    }
}

/// One genre. Its albums (paged grid) with the genre's songs below (paged
/// list); each loads on when its last entry appears. Existing building
/// blocks only: `CoverGrid`+`AlbumCell` and `MusicSongRow`.
struct MusicGenreDetailPage: View {
    let genre: MusicGenre
    @ObservedObject var playerCoordinator: PlayerCoordinator
    @State private var albumList = PagedList<LibraryItem>()
    @State private var songList = PagedList<MusicTopSong>()
    @State private var isLoading = true
    @State private var runs = PageRuns()
    @State private var albumRuns = PageRuns()
    @State private var songRuns = PageRuns()
    @State private var serverMissing = false

    static let albumPageSize = 100
    static let songPageSize = 50
    private let albumColumns = CoverGridLayout.columns
    private var albums: [LibraryItem] { albumList.items }
    private var songs: [MusicTopSong] { songList.items }
    /// Each list's own failure, so a page of one never hides that of the other.
    private var failure: String? { albumList.failure ?? songList.failure }

    var body: some View {
        MusicPageBody(state: .of(serverMissing: serverMissing, asked: runs.hasStarted, isEmpty: albums.isEmpty && songs.isEmpty,
                                 isLoading: isLoading, failure: failure),
                      emptyTitle: "No music",
                      retry: { Task { await load() } }) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: TabContentLayout.sectionSpacing) {
                        if !albums.isEmpty {
                            RowHeading.plain("Albums")
                            CoverGrid(columns: albumColumns) {
                                ForEach(albums) { album in
                                    AlbumCell(item: album, playerCoordinator: playerCoordinator)
                                        .onAppear {
                                            if album.id == albums.last?.id { Task { await loadMoreAlbums() } }
                                        }
                                }
                            }
                            .padding(.horizontal)
                            if albumRuns.isRunning {
                                ProgressView().frame(maxWidth: .infinity).padding()
                            }
                        }
                        if !songs.isEmpty {
                            RowHeading.plain("Songs")
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(songs) { entry in
                                    MusicSongRow(entry: entry, playerCoordinator: playerCoordinator)
                                        .onAppear {
                                            if entry.id == songs.last?.id { Task { await loadMoreSongs() } }
                                        }
                                }
                                if songRuns.isRunning && !songs.isEmpty {
                                    ProgressView().frame(maxWidth: .infinity).padding()
                                }
                            }
                        }
                        // A failed half or next page is said under what the
                        // page shows; with nothing shown it is the page's sentence.
                        if LoadFailedView.saysNextPage(failed: failure != nil, showsNothing: albums.isEmpty && songs.isEmpty) {
                            LoadFailedView(form: .line, sentence: "Could not load more.") {
                                Task { await load() }
                            }
                            .padding(.horizontal)
                        }
                    }
                    .padding(.top, TabContentLayout.topInset)
                    .bottomBarClearance()
                }
        }
        .navigationTitle(Text(genre.name))
        .task { if albums.isEmpty, songs.isEmpty { await load() } }
        .reasksOnSourcesChange(serverMissing: $serverMissing, asked: { runs.hasStarted }, reachable: { music.isAvailable },
                               reload: { await load() })
    }

    /// The one grip on the device's music source for both halves.
    private var music: MusicProvider { AppSession.shared.musicProvider }

    /// Both halves. A failed half keeps the other (stale beats empty); a
    /// page that stays empty after a failure says so with retry, never
    /// "no music". Every call is a new generation for both halves: the
    /// newest load wins, and a song page in flight lands in the old one.
    private func load() async {
        let run = runs.reset()
        // The first page holds the albums' run, so none loads on behind the
        // list it replaces.
        albumRuns.reset()
        guard let albumRun = albumRuns.begin() else { return }
        isLoading = true
        defer { if runs.isCurrent(run) { isLoading = false } }
        let provider = music
        let name = genre.name
        let outcome = await MusicPageLoad.run("genre albums", reachable: provider.isAvailable,
                                              isCurrent: { runs.isCurrent(run) }) {
            try await Self.moreAlbums(of: name, behind: PagedList(), from: provider)
        }
        albumRuns.end(albumRun)
        guard !outcome.isCancelled else { return }
        serverMissing = outcome.isMissing
        albumList = Self.landed(outcome, on: albumList)
        guard !serverMissing else { return }
        songRuns.reset()
        songList = PagedList()
        await loadMoreSongs()
    }

    /// The genre's albums with the page behind those held.
    static func moreAlbums(of genre: String, behind held: PagedList<LibraryItem>,
                           from provider: MusicProvider) async throws -> PagedList<LibraryItem> {
        var list = held
        list.take(try await provider.genreAlbums(genre: genre, offset: held.received, size: albumPageSize),
                  asked: albumPageSize)
        return list
    }

    /// The genre's songs with the page behind those held.
    static func moreSongs(of genre: String, behind held: PagedList<MusicTopSong>,
                          from provider: MusicProvider) async throws -> PagedList<MusicTopSong> {
        var list = held
        list.take(try await provider.genreSongs(genre: genre, offset: held.received, size: songPageSize),
                  asked: songPageSize)
        return list
    }

    /// A list after its next page: what came, or the list held with the
    /// sentence of a page that did not.
    static func landed<Item: Identifiable>(_ outcome: MusicPageLoad.Outcome<PagedList<Item>>, on held: PagedList<Item>) -> PagedList<Item> {
        var list = outcome.value ?? held
        if let sentence = outcome.failure { list.failure = sentence }
        return list
    }

    private func loadMoreAlbums() async {
        guard !albumList.ended, let run = albumRuns.begin() else { return }
        defer { albumRuns.end(run) }
        let provider = music
        let name = genre.name
        let held = albumList
        let outcome = await MusicPageLoad.run("genre albums offset=\(held.received)", reachable: provider.isAvailable,
                                              isCurrent: { albumRuns.isCurrent(run) }) {
            try await Self.moreAlbums(of: name, behind: held, from: provider)
        }
        guard !outcome.isCancelled else { return }
        if outcome.isMissing { serverMissing = true }
        albumList = Self.landed(outcome, on: held)
    }

    private func loadMoreSongs() async {
        guard !songList.ended, let run = songRuns.begin() else { return }
        defer { songRuns.end(run) }
        let provider = music
        let name = genre.name
        let held = songList
        let outcome = await MusicPageLoad.run("genre songs offset=\(held.received)", reachable: provider.isAvailable,
                                              isCurrent: { songRuns.isCurrent(run) }) {
            try await Self.moreSongs(of: name, behind: held, from: provider)
        }
        guard !outcome.isCancelled else { return }
        if outcome.isMissing { serverMissing = true }
        songList = Self.landed(outcome, on: held)
    }
}


/// Every row has a page; for the shelves it is ONE parameterised page.
/// The full grid behind "Recently Played" and "Recently Added". Loads a wider
/// cut than the 20-item row source (the shelf API has no paging; 100 is the
/// honest upper request, the server may return less). A tap opens the
/// album page (`AlbumCell`), as in the row.
struct MusicShelfPage: View {
    @Environment(\.pushMusicRoute) private var pushRoute
    let shelf: MusicShelf
    @ObservedObject var playerCoordinator: PlayerCoordinator
    @State private var items: [LibraryItem] = []
    @State private var isLoading = false
    @State private var runs = PageRuns()
    @State private var failure: String?
    @State private var serverMissing = false

    private let columns = CoverGridLayout.columns

    private var title: LocalizedStringKey {
        shelf == .recent ? "Recently Played" : "Recently Added"
    }

    /// The one grip on the device's music source for this page.
    private var music: MusicProvider { AppSession.shared.musicProvider }

    var body: some View {
        ScrollView {
            MusicPageBody(state: .of(serverMissing: serverMissing, asked: runs.hasStarted, isEmpty: items.isEmpty,
                                     isLoading: isLoading, failure: failure),
                          emptyTitle: "No music",
                          retry: { Task { await load() } }) {
                CoverGrid(columns: columns) {
                    ForEach(items) { album in
                        AlbumCell(item: album, playerCoordinator: playerCoordinator)
                    }
                }
                .padding(.horizontal)
            }
        }
        .navigationTitle(Text(title))
        .navigationBarTitleDisplayMode(.inline)
        .bottomBarClearance()
        .task { if items.isEmpty { await load() } }
        .reasksOnSourcesChange(serverMissing: $serverMissing, asked: { runs.hasStarted }, reachable: { music.isAvailable },
                               reload: { await load() })
    }

    /// Every call is a new generation: the newest load wins.
    private func load() async {
        let run = runs.reset()
        isLoading = true
        defer { if runs.isCurrent(run) { isLoading = false } }
        let provider = music
        let shelf = shelf
        let outcome = await MusicPageLoad.run("shelf", reachable: provider.isAvailable,
                                              isCurrent: { runs.isCurrent(run) }) {
            try await provider.albumShelf(shelf: shelf, size: 100)
        }
        guard !outcome.isCancelled else { return }
        serverMissing = outcome.isMissing
        failure = outcome.failure
        if let loaded = outcome.value { items = loaded }
    }
}

/// The free-music (Jamendo) page behind Home's row. Tile grid;
/// a tap plays, "Details" opens the title's page, which carries the
/// ToS-mandated attribution as the player does.
struct FreeJamendoPage: View {
    @Environment(\.pushMusicRoute) private var pushRoute
    @ObservedObject var playerCoordinator: PlayerCoordinator
    /// Who answers for Jamendo; a witness hands in its own.
    var clients: CatalogClients = .live
    @State var items: [LibraryItem] = []
    @State private var isLoading = false
    @State private var loadFailed = false
    /// The switch of the source, watched: the settings lie over the open
    /// page, so it hears both ways of the switch without appearing again.
    @AppStorage(ExternalSources.jamendo.storageKey, store: AppStorageKeys.store) private var sourceIsOn = true
    /// Server-loaded genre rows (shelf key → row items). Empty shelves
    /// hide themselves after the answer (an empty shelf would say there is
    /// nothing, which is not what the server answered).
    @State private var shelfRows: [String: [LibraryItem]] = [:]
    /// Genre shelves that could not be asked (shelf key → reason).
    @State private var shelfFailures: [String: String] = [:]

    private let columns = CoverGridLayout.columns

    var body: some View {
        ScrollView {
            if items.isEmpty && !sourceIsOn {
                SourceOffPage(title: Text("Music (Jamendo)"), systemImage: "music.note")
            } else if items.isEmpty && isLoading {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            } else if items.isEmpty && loadFailed {
                // Same rule as the shelves: a failed load is not "no music".
                LoadFailedView(form: .page(title: Text("Music (Jamendo)"), systemImage: "music.note")) {
                    Task { await loadAll() }
                }
            } else if items.isEmpty {
                // Jamendo answered without tracks twice (the loader asked
                // again): the page says so and offers another try.
                LoadFailedView(form: .page(title: Text("Music (Jamendo)"), systemImage: "music.note"),
                               sentence: "Jamendo answered without tracks right now.") {
                    Task { await loadAll() }
                }
            } else {
                // Genre shelf rows FIRST (blueprint form. Row +
                // entry chevron onto the server-paged shelf grid), the weekly
                // popularity trove below. Each row loads SERVER-side via the
                // tags parameter. No local filtering of a 200 pool.
                LazyVStack(alignment: .leading, spacing: TabContentLayout.sectionSpacing) {
                    ForEach(CatalogGenreAxis.musicShelves, id: \.key) { shelf in
                        if let rowItems = shelfRows[shelf.key], !rowItems.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                RowHeading.entry(verbatim: shelf.title,
                                                 destination: MusicRoute.jamendoShelf(shelf.key))
                                jamendoTileRow(rowItems)
                            }
                        }
                    }
                    if !sourceIsOn && Self.lacksShelves(rows: shelfRows, failures: shelfFailures) {
                        TitleProblem.sourceOffLine
                    }
                    if ShelvesFailedLine.isShown(failed: shelfFailures.count) {
                        ShelvesFailedLine(someArrived: shelfRows.values.contains { !$0.isEmpty }) { Task { await loadAll() } }
                    }
                    RowHeading.plain("Popular This Week")
                    CoverGrid(columns: columns) {
                        ForEach(items) { item in
                            // A tap plays (music), the context menu shows details.
                            FreeCatalogBookTile(
                                item: item,
                                placeholderSystemImage: "music.note",
                                onTap: {
                            Task {
                                await CatalogTap.open(item: item, coordinator: playerCoordinator,
                                                      pushMusicRoute: { pushRoute($0) })
                            }
                        })
                            .contextMenu {
                                CatalogDetailsButton(itemId: item.id)
                        CatalogQueueButtons(itemId: item.id)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
        .navigationTitle(Text("Music (Jamendo)"))
        .navigationBarTitleDisplayMode(.inline)
        .catalogShuffleActions {
            await CatalogShuffle.playJamendo(coordinator: playerCoordinator)
        }
        .bottomBarClearance()
        .loads(whileOn: sourceIsOn) { _ in
            if items.isEmpty {
                await loadAll()
            } else if Self.lacksShelves(rows: shelfRows, failures: shelfFailures) {
                await loadShelves()
            }
        }
    }

    /// Whether a shelf was never answered: neither a row, an empty one
    /// included, nor a failure. A page left while its shelves loaded asks
    /// for them again when it is back.
    static func lacksShelves(rows: [String: [LibraryItem]], failures: [String: String]) -> Bool {
        CatalogGenreAxis.musicShelves.contains { rows[$0.key] == nil && failures[$0.key] == nil }
    }

    func loadAll() async {
            guard sourceIsOn else { return }
            isLoading = true
            loadFailed = false
            defer { isLoading = false }
            switch await JamendoLoader.trove(limit: 60, using: clients) {
            case .loaded(let loaded, _): items = loaded
            case .failed: loadFailed = true
            case .cancelled: return
            }
            await loadShelves()
    }

    /// The failure TRAVELS instead of being swallowed: a page whose shelves
    /// could not be asked says so; a shelf that answered empty stays honestly
    /// absent. Each row shows as soon as its shelf answered, while the next
    /// one is still being asked.
    private func loadShelves() async {
        guard sourceIsOn else { return }
        let shelves = await JamendoLoader.shelves(using: clients) { key, row in shelfRows[key] = row }
        shelfFailures = shelves.failures
    }

    private func jamendoTileRow(_ rowItems: [LibraryItem]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(rowItems) { item in
                    // A music tile: a tap plays, "Details" opens the title's page.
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
                    }
                }
            }
            .padding(.horizontal)
        }
        .rowReachesUnderSideColumn()
    }
}

/// One Jamendo genre shelf as a full grid. Pages SERVER-side over the
/// tags query (offset), same tile language as the trove.
struct JamendoShelfPage: View {
    @Environment(\.pushMusicRoute) private var pushRoute
    let shelfKey: String
    @ObservedObject var playerCoordinator: PlayerCoordinator
    /// Who answers for Jamendo; a witness hands in its own.
    var clients: CatalogClients = .live
    @State var items: [LibraryItem] = []
    @State private var runs = PageRuns()
    @State private var reachedEnd = false
    @State private var loadFailed = false
    @State private var offset = 0
    /// The switch of the source, watched as on `FreeJamendoPage`.
    @AppStorage(ExternalSources.jamendo.storageKey, store: AppStorageKeys.store) private var sourceIsOn = true
    /// The active choice of mood, tempo and instrumental.
    @State var filter = JamendoFilter.none

    private let columns = CoverGridLayout.columns
    private let pageSize = 40

    private var title: String {
        CatalogGenreAxis.musicShelves.first { $0.key == shelfKey }?.title ?? shelfKey
    }

    var body: some View {
        ScrollView {
            filterBar
                .padding(.top, TabContentLayout.topInset)
            CoverGrid(columns: columns) {
                ForEach(items) { item in
                    // A tap plays (music), the context menu shows details.
                    FreeCatalogBookTile(
                        item: item,
                        placeholderSystemImage: "music.note",
                        onTap: {
                            Task {
                                await CatalogTap.open(item: item, coordinator: playerCoordinator,
                                                      pushMusicRoute: { pushRoute($0) })
                            }
                        })
                    .contextMenu {
                        CatalogDetailsButton(itemId: item.id)
                        CatalogQueueButtons(itemId: item.id)
                    }
                }
                // The next page only: the first one belongs to `loads`, whose
                // run ends when the switch of the source goes off.
                if !items.isEmpty && !reachedEnd && !loadFailed {
                    Color.clear.frame(height: 1)
                        .onAppear { Task { await load() } }
                }
            }
            .padding(.horizontal)
            // The archive shelves' pattern, reused: a page never goes black
            // without a word. Loading spins, a failed load says so WITH a way
            // back in, and a truly empty shelf says that instead.
            if runs.isRunning {
                ProgressView().frame(maxWidth: .infinity).padding()
            } else if items.isEmpty && !sourceIsOn {
                SourceOffPage(title: Text(verbatim: title), systemImage: "music.note")
                    .padding(.top, 40)
            } else if items.isEmpty && !loadFailed && !runs.isRunning && filter.isActive {
                // A filter that leads to zero hits SAYS so instead of
                // showing an empty surface, and it can be taken back from
                // here, so the row is not read as broken.
                EmptyStateView("No tracks with this filter", systemImage: "line.3.horizontal.decrease",
                               description: Text("The shelf has titles, this combination has none.")) {
                    Button("Reset filter") { applyFilter(.none) }
                }
                .padding(.top, 40)
            } else if items.isEmpty && loadFailed {
                LoadFailedView(form: .page(title: Text(verbatim: title), systemImage: "music.note"),
                               sentence: "This shelf could not be loaded. Check your connection.") {
                    Task { await load(retry: true) }
                }
                .padding(.top, 40)
            } else if items.isEmpty && reachedEnd {
                EmptyStateView("Nothing in this shelf right now.", systemImage: "music.note")
                    .padding(.top, 40)
            } else if !sourceIsOn && !reachedEnd {
                TitleProblem.sourceOffLine.padding(.horizontal)
            } else if LoadFailedView.saysNextPage(failed: loadFailed, showsNothing: items.isEmpty) {
                // A failed next page took the trigger away; it is said under
                // the titles, with a way back in.
                LoadFailedView(form: .line, sentence: "Could not load more.") {
                    Task { await load(retry: true) }
                }
                .padding(.horizontal)
            }
            Color.clear.frame(height: 1).bottomBarClearance()
        }
        .navigationTitle(Text(verbatim: title))
        .navigationBarTitleDisplayMode(.inline)
        .loads(whileOn: sourceIsOn) { _ in await load() }
    }

    /// Mood and tempo as FILTERS on a shelf's full page, instrumental as a
    /// SWITCH. No rows of their own.
    ///
    /// Jamendo filters all three SERVER-side (probed at the endpoint), so the
    /// page throws nothing away afterwards.
    @ViewBuilder
    private var filterBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                filterChip(title: String(localized: "Instrumental"),
                           selected: filter.instrumentalOnly) {
                    var next = filter; next.instrumentalOnly.toggle(); applyFilter(next)
                }
                ForEach(JamendoFilter.Tempo.allCases, id: \.rawValue) { tempo in
                    filterChip(title: Self.tempoTitle(tempo), selected: filter.tempo == tempo) {
                        var next = filter
                        next.tempo = filter.tempo == tempo ? nil : tempo
                        applyFilter(next)
                    }
                }
                ForEach(JamendoFilter.Mood.allCases, id: \.rawValue) { mood in
                    filterChip(title: Self.moodTitle(mood), selected: filter.mood == mood) {
                        var next = filter
                        next.mood = filter.mood == mood ? nil : mood
                        applyFilter(next)
                    }
                }
            }
            .padding(.horizontal)
        }
        .rowReachesUnderSideColumn()
    }

    private func filterChip(title: String, selected: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary),
                            in: Capsule())
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .contentShape(Capsule())
        // The color alone says it only to who sees it.
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private static func tempoTitle(_ tempo: JamendoFilter.Tempo) -> String {
        switch tempo {
        case .slow: String(localized: "Slow")
        case .medium: String(localized: "Medium")
        case .fast: String(localized: "Fast")
        }
    }

    private static func moodTitle(_ mood: JamendoFilter.Mood) -> String {
        switch mood {
        case .energetic: String(localized: "Energetic")
        case .happy: String(localized: "Happy")
        case .emotional: String(localized: "Emotional")
        case .romantic: String(localized: "Romantic")
        case .upbeat: String(localized: "Upbeat")
        }
    }

    /// Every change resets the page, otherwise filtered and unfiltered hits
    /// would mix in one grid.
    private func applyFilter(_ next: JamendoFilter) {
        guard next != filter else { return }
        filter = next
        items = []
        offset = 0
        reachedEnd = false
        loadFailed = false
        // A page of the old filter still in flight lands in the old
        // generation and is dropped; the new filter loads right away.
        runs.reset()
        Task { await load() }
    }

    func load(retry: Bool = false) async {
        guard !runs.isRunning, !reachedEnd else { return }
        guard sourceIsOn else { return }
        if retry { loadFailed = false }
        guard !loadFailed, let run = runs.begin() else { return }
        defer { runs.end(run) }
        let result = await JamendoLoader.shelfPage(shelfKey: shelfKey, limit: pageSize,
                                                   offset: offset, filter: filter, using: clients)
        // This page has its own loader, so it asks the one superseded rule itself.
        if MusicPageLoad.superseded("jamendo shelf", runs.isCurrent(run)) { return }
        switch result {
        case .loaded(let new, let fetched):
            var seen = Set(items.map(\.id))
            items += new.filter { seen.insert($0.id).inserted }
            offset += pageSize
            // "There is no more" is an answer only a SUCCESSFUL fetch can
            // give: after a failed one the page keeps its anchor and tries
            // again.
            if fetched < pageSize { reachedEnd = true }
        case .failed:
            loadFailed = true
        case .cancelled:
            return
        }
    }
}

/// The page of one playlist. Deliberately plain: a list of ids, and every
/// row resolves itself when it is shown.
///
/// An entry THIS device cannot resolve (a server title without a connected
/// server, a file that never lay here) is **kept visibly, not removed**. It
/// says why it is not playable right now and is skipped during playback.
/// Resolvability is a property of the DEVICE, never of the entry; otherwise
/// device B would trim device A's list.
struct MaerPlaylistPage: View {
    @Environment(\.itemRouter) private var router
    @Environment(\.dismiss) private var dismiss
    let playlistId: String
    @ObservedObject var playerCoordinator: PlayerCoordinator
    /// The device's lists; a witness hands in its own.
    @ObservedObject var store = MaerPlaylists.shared
    // What a routine's rule picks moves with these besides the list, so the
    // page draws its lines again on each.
    @ObservedObject private var answerSources = RoutineAnswerSources.shared
    @State private var renaming = false
    @State private var newName = ""
    /// Deleting the playlist goes to every device: it asks first, as the
    /// card and the album page do.
    @State private var deleting = false
    /// Reordering and deleting, switched from the page's menu.
    @State private var editMode: EditMode = .inactive
    /// Counts the passes in which the sources named covers the page lacked;
    /// the body reads it, so the page draws its covers again.
    @State private var coverRound = 0

    private var playlist: MaerPlaylists.Playlist? { store.playlist(id: playlistId) }

    var body: some View {
        // In a wide window the head stands beside the titles, divided at the
        // fold (`DetailListColumns`), as on a server playlist. The round is
        // read here, so a pass that learned covers draws head and rows anew.
        let round = coverRound
        // Held once per pass: the head's buttons and every rule's line read
        // the same answer.
        let held = playlist.map { RoutinePlayback.held($0, in: store) }
        DetailListColumns {
            if let playlist, let held { header(playlist, start: held.start, round: round) }
        } rows: {
            if let playlist {
                if playlist.isRescue, let reason = playlist.rescueReason, !reason.isEmpty {
                    // A rescue copy says what it is, right where it is.
                    Section {
                        Label { Text(verbatim: reason) } icon: { Image(systemName: "doc.on.doc") }
                            .font(.footnote)
                            .foregroundStyle(.groundGrey)
                    }
                }
                // A title whose server is not set up here is hidden, not
                // removed; edits name places in the whole list.
                let shown = PlaylistShown.entries(playlist.itemIds) { store.resolution(of: $0, in: playlist).reason }
                Section {
                    ForEach(shown, id: \.self) { id in
                        if let line = held?.lines[id] {
                            RoutineRuleRow(line: line, carried: playlist.carried(for: id),
                                           cover: PlaylistCardSource.deviceCover(of: id, in: playlist, router: router))
                        } else {
                            row(id)
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets { store.remove(itemId: shown[index], from: playlistId) }
                    }
                    .onMove { source, destination in
                        store.move(playlistId: playlistId,
                                   from: PlaylistShown.wholeOffsets(source, shown: shown, all: playlist.itemIds),
                                   to: PlaylistShown.wholeDestination(destination, shown: shown, all: playlist.itemIds))
                    }
                } footer: {
                    // Explained once, calmly, not on every add.
                    // The plain list of the frame gives a footer no style of
                    // its own; the note reads small and quiet, as before.
                    Text(MaerPlaylistFooter.text(anyMusicServer: !PlaylistPresenter.servers(for: []).isEmpty,
                                                 routine: playlist.isRoutine))
                        .font(.footnote)
                        .foregroundStyle(.groundGrey)
                }
            }
        }
        .environment(\.editMode, $editMode)
        .untitledDetailPage()
        .coverGround(.list(playlist, id: playlistId, router: router))
        // The page's actions stand in one place, its menu; editing too.
        .pageActions("maer-playlist-actions") {
            Button {
                withAnimation { editMode = editMode.isEditing ? .inactive : .active }
            } label: {
                if editMode.isEditing {
                    Label("Done", systemImage: "checkmark")
                } else {
                    Label("Edit", systemImage: "arrow.up.arrow.down")
                }
            }
            .accessibilityIdentifier("playlist-edit")
            Button {
                newName = playlist?.name ?? ""
                renaming = true
            } label: { Label("Rename", systemImage: "pencil") }
            Button(role: .destructive) {
                deleting = true
            } label: { Label("Delete", systemImage: "trash") }
        }
        .asksBeforeDeletingPlaylist(isPresented: $deleting) { store.delete(playlistId: playlistId) }
        // Deleted here or on another device: the page has nothing left to
        // show and closes, as a server playlist's page does.
        .onChange(of: playlist == nil) { _, gone in if gone { dismiss() } }
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { store.rename(playlistId: playlistId, to: newName) }
                .disabled(PlaylistNaming.name(typed: newName) == nil)
            Button("Cancel", role: .cancel) {}
        }
        // Entries added before the snapshots existed get theirs here, on the
        // device that can still resolve them.
        // An entry whose source has not named its cover yet (a music server
        // song met nowhere else) is asked once the page shows.
        .task {
            store.backfillTitles(playlistId: playlistId)
            if let ids = playlist?.itemIds, await router.learnCovers(ids) { coverRound += 1 }
        }
    }

    /// The one head of a detail page: the list's mosaic, its name and count,
    /// Play in order and Shuffle over what this device can play; an episode
    /// a rule picked resumes when it comes first, in order or shuffled.
    private func header(_ playlist: MaerPlaylists.Playlist, start: RoutinePlayback.Start, round: Int) -> some View {
        let playable = start.items
        return DetailHeader(title: playlist.name) { side in
            PlaylistArtwork(playlistID: playlist.id,
                            coverURLs: PlaylistCardSource.deviceCovers(playlist, router: router, limit: .max))
                .id(round)
                .frame(maxWidth: side ?? 240)
                .coverCard()
        } lines: {
            Text("\(PlaylistShown.entries(playlist.itemIds) { store.resolution(of: $0, in: playlist).reason }.count) tracks")
                .font(.caption).foregroundStyle(.groundGrey)
        } actions: {
            HStack(spacing: 12) {
                DetailMainButton(title: String(localized: "Play"), systemImage: "play.fill") {
                    Task { await RoutinePlayback.startOrSay(playlist, in: store, on: playerCoordinator) }
                }
                .disabled(playable.isEmpty)
                ShufflePlayButton(playerCoordinator: playerCoordinator, style: .icon) { .of(playable, resuming: start.fromRule) }
                    .font(.title3)
                    .disabled(playable.isEmpty)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func row(_ id: String) -> some View {
        // THE seam answers: a playable item (known here, or a catalogue id
        // named by its snapshot), or the reason it is not playable on this
        // device. The row never decides on its own what resolves.
        let carried = playlist?.carried(for: id)
        let resolution = playlist.map { store.resolution(of: id, in: $0) }
            ?? router.resolve(id, nil)
        let item = resolution.item
        let title = carried?.title ?? item?.media?.metadata?.title ?? item?.title ?? id
        // A STUB row (self-describing catalogue id, no snapshot yet) names
        // itself by fetching its detail; the won snapshot is written back
        // and travels with the list.
        let needsName = carried == nil && item?.media == nil
        Button {
            if let item { Task { await playerCoordinator.open(item: item) } }
        } label: {
            // The one row of every playlist: cover, title, artist. An entry
            // this device cannot play is visibly kept instead of silently
            // removed, WITH the reason; resolvability is a property of the
            // DEVICE, never of the entry. A Mär list mixes both servers, so
            // the artist carries its source.
            let artist = carried?.subtitle ?? item?.author
            TrackRowLabel(lead: .cover(playlist.flatMap { PlaylistCardSource.deviceCover(of: id, in: $0, router: router) },
                                       placeholder: MediaFamily.placeholderSymbol(for: id)),
                          title: title,
                          artist: artist,
                          origin: artist == nil ? nil : router.sourceLabel(id),
                          unavailable: resolution.reason.map(Self.reasonText),
                          playing: TrackPlaying.Row(ownId: id),
                          coordinator: playerCoordinator)
                .foregroundStyle(item == nil ? .secondary : .primary)
                .task(id: id) {
                    guard needsName else { return }
                    await store.fetchMissingTitles([id], playlistId: playlistId)
                }
        }
        .buttonStyle(.plain)
        .disabled(item == nil)
    }

    /// The reason in the person's words. One place for the sentences.
    static func reasonText(_ reason: UnavailableReason) -> String {
        switch reason {
        case .sourceNotConfigured: return String(localized: "Not available on this device: the source is not set up here")
        case .notInLibrary: return String(localized: "Not available on this device: not in this device's library")
        case .fileNotOnDevice: return String(localized: "Not available on this device: the file is not on this device")
        case .showNotFollowed: return String(localized: "Not available on this device: the show is not followed here")
        case .unknownSource: return String(localized: "Not available on this device: unknown source")
        // A rule this version reads has its own row; this is one it cannot.
        case .routineRule: return String(localized: "A routine rule this version cannot read: the routine starts without it")
        }
    }
}
