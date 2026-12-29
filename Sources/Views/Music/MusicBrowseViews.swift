// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import OSLog

/// The artists as a list. Every row carries a round thumbnail (server image,
/// else the deterministic color circle with the initial), name and album
/// count. Topped by the portrait row: a horizontal strip of ONLY artists with a real image (no color
/// circles there; it appears from ~4 images up and degrades silently).
/// Missing images resolve through the no-key chain in ArtistPortraitService
/// (server → MusicBrainz → Wikidata → Commons), lazily per visible row.
struct MusicArtistsView: View {
    @Environment(\.itemRouter) private var router
    /// The artists the page was opened with; none also when they did not
    /// come, and then the page asks for them itself.
    let artists: [MusicArtist]
    @ObservedObject var playerCoordinator: PlayerCoordinator
    /// Who answers for the lists; a witness hands in its own.
    var source: MusicSource = .live
    /// The artists the page asked for itself; nil until an answer came.
    @State private var asked: [MusicArtist]?
    /// The switch of the music account the artists belong to.
    @State private var loadedUnder: Int?
    @State private var isLoading = false
    @State private var runs = PageRuns()
    @State private var failure: String?
    @State private var serverMissing = false
    @State private var query = ""
    /// Portrait row content: artists with a RESOLVED real image (filled lazily
    /// as rows resolve; the row appears once ≥4 exist).
    @State private var portraitRow: [MusicArtist] = []
    /// The width of a name under its portrait, growing with the text.
    @ScaledMetric(relativeTo: .caption2) private var portraitNameWidth: CGFloat = 76

    /// The artists on the page: the page's own answer over those it was
    /// opened with, and none of a server that is not here.
    static func held(asked: [MusicArtist]?, opened: [MusicArtist], serverMissing: Bool) -> [MusicArtist] {
        serverMissing ? [] : asked ?? opened
    }

    private var held: [MusicArtist] { Self.held(asked: asked, opened: artists, serverMissing: serverMissing) }

    /// Every call is a new generation: the newest load wins. The artists of
    /// another account go first, also when the new one does not answer.
    private func load() async {
        let run = runs.reset()
        let account = source.account()
        if let loadedUnder, loadedUnder != account {
            asked = []
            portraitRow = []
        }
        loadedUnder = account
        isLoading = true
        defer { if runs.isCurrent(run) { isLoading = false } }
        let outcome = await MusicPageLoad.run("artists", reachable: source.reachable(),
                                              isCurrent: { runs.isCurrent(run) }) {
            try await source.artists()
        }
        guard !outcome.isCancelled else { return }
        serverMissing = outcome.isMissing
        failure = outcome.failure
        if let loaded = outcome.value { asked = loaded }
    }

    private var shown: [MusicArtist] {
        guard !query.isEmpty else { return held }
        return held.filter { ($0.name ?? "").localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if portraitRow.count >= 4, query.isEmpty, !serverMissing {
                Section {
                    ScrollView(.horizontal) {
                        HStack(spacing: 14) {
                            ForEach(portraitRow) { artist in
                                NavigationLink(value: MusicRoute.artist(artist)) {
                                    VStack(spacing: 4) {
                                        ArtistPortraitCircle(artist: artist, size: 72, onResolved: nil)
                                        Text(artist.name ?? "")
                                            .font(.caption2)
                                            .lineLimit(1)
                                            .frame(width: portraitNameWidth)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 0))
                    .listRowSeparator(.hidden)
                }
            }
            Section {
                ForEach(shown) { artist in
                    NavigationLink(value: MusicRoute.artist(artist)) {
                        HStack(spacing: 12) {
                            ArtistPortraitCircle(artist: artist, size: 44) { resolved in
                                // Feed the portrait row as images resolve. Only real
                                // images, first-come order, no duplicates.
                                if resolved, !portraitRow.contains(where: { $0.id == artist.id }) {
                                    portraitRow.append(artist)
                                }
                            }
                            Text(artist.name ?? String(localized: "Unknown Artist"))
                                .lineLimit(1)
                            // Both servers' artists stand side by side, not
                            // merged; the capsule tells two "Cure" apart.
                            if let source = router.sourceLabel(artist.itemId) {
                                OriginCapsule(compact: true, text: source, systemImage: nil)
                            }
                            Spacer()
                            if let count = artist.albumCount {
                                Text("\(count)").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic))
        .navigationTitle("Artists")
        .navigationBarTitleDisplayMode(.inline)
        .barAwareList()
        .overlay {
            if held.isEmpty {
                MusicPageBody(state: .of(serverMissing: serverMissing, asked: runs.hasStarted, isEmpty: true,
                                         isLoading: isLoading, failure: failure),
                              emptyTitle: "No music", retry: { Task { await load() } }) { EmptyView() }
            }
        }
        .task {
            loadedUnder = loadedUnder ?? source.account()
            if held.isEmpty { await load() }
        }
        .reasksOnSourcesChange(serverMissing: $serverMissing, asked: { runs.hasStarted }, reachable: { source.reachable() },
                               reload: { await load() })
    }
}

/// Round artist portrait: server image or the open-source chain (lazy,
/// session-cached incl. negatives), else the deterministic color circle with
/// the initial. The artist ALWAYS appears. Plain state, no observers
/// (cell-cost convention).
struct ArtistPortraitCircle: View {
    let artist: MusicArtist
    var size: CGFloat = 44
    /// Reports whether a REAL image resolved (feeds the portrait row).
    var onResolved: ((Bool) -> Void)? = nil
    @State private var imageURL: URL?
    /// The flip re-runs the task (id below). Off swaps to the
    /// color circle IMMEDIATELY, no app restart.
    @AppStorage(AppStorageKeys.musicArtistImagesOnline) private var webImages = true

    var body: some View {
        ZStack {
            if let imageURL {
                CachedAsyncImage(url: imageURL, useThumbnail: true) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    initialCircle
                }
            } else {
                initialCircle
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: "\(artist.itemId)-\(webImages)") {
            let info = await AppSession.shared.musicProvider(for: artist.itemId).artistInfo(artistId: artist.id)
            // The tile stays a moment before the portrait chain is asked
            // (`TileDwell`); the server above is the person's own.
            let resolved = await TileDwell.standing {
                await ArtistPortraitService.shared.portraitURL(
                    artistKey: artist.itemId, name: artist.name,
                    serverImageURL: info?.imageURL,
                    musicBrainzId: info?.musicBrainzId)
            }
            // ONE policy decides what renders (and names the source
            // in the log).
            let source = ArtistImagePolicy.source(serverImageURL: info?.imageURL,
                                                  webImageURL: resolved, webEnabled: webImages)
            Logger.music.notice(
                "MUSICART surface=\(size >= 64 ? "strip" : "list", privacy: .public) source=\(source.rawValue, privacy: .public) host=\(resolved?.host ?? "-", privacy: .public) webToggle=\(webImages)")
            imageURL = ArtistImagePolicy.rendered(serverImageURL: info?.imageURL,
                                                  webImageURL: resolved, webEnabled: webImages)
            onResolved?(imageURL != nil)
        }
    }

    private var initialCircle: some View {
        PlaylistArtwork.color(for: artist.id)
            .overlay(
                Text(String((artist.name ?? "?").prefix(1)).uppercased())
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.white))
    }
}

/// One artist's page: header (image + expandable bio), albums grid, top songs
/// (tap-to-play) and similar artists that exist in the OWN library. All
/// metadata sections are best-effort. Servers without agents show none.
struct MusicArtistView: View {
    let artist: MusicArtist
    @ObservedObject var playerCoordinator: PlayerCoordinator

    @State private var albums: [LibraryItem] = []
    /// The albums could not be fetched: not "an artist without albums".
    @State private var albumsFailed = false
    @State private var loading = true
    @State private var info: MusicArtistInfo?
    @State private var topSongs: [MusicTopSong] = []
    @State private var similarInLibrary: [MusicArtist] = []
    @State private var bioExpanded = false
    /// Rank column scales with Dynamic Type.
    @ScaledMetric(relativeTo: .subheadline) private var rankWidth: CGFloat = 22

    private let columns = CoverGridLayout.columns

    var body: some View {
        // In a wide window the header stands beside the albums, divided at
        // the fold (`DetailScrollColumns`).
        DetailScrollColumns(spacing: 22) {
            header
        } content: {
                if loading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                } else if albumsFailed {
                    LoadFailedView(form: .line) { Task { await loadAlbums() } }
                        .padding(.horizontal)
                } else {
                    CoverGrid(columns: columns) {
                        ForEach(albums) { album in
                            AlbumCell(item: album, playerCoordinator: playerCoordinator)
                        }
                    }
                    .padding(.horizontal)
                }
                topSongsSection
                similarSection
        }
        .untitledDetailPage()
        .coverGround(.cover(ArtistImagePolicy.rendered(serverImageURL: info?.imageURL, webImageURL: nil, webEnabled: false)))
        .task(id: artist.id) {
            await loadAlbums()
            let read = await music.artistInfo(artistId: artist.id)
            guard !Task.isCancelled else { return }
            info = read
            Logger.music.notice(
                "MUSICART surface=detail source=\(info?.imageURL == nil ? "none" : "server", privacy: .public) host=\(info?.imageURL?.host ?? "-", privacy: .public)")
            let songs = await music.topSongs(artistId: artist.id)
            guard !Task.isCancelled else { return }
            topSongs = songs
            // Similar artists limited to those present in the own library.
            // Foreign names without library content would dead-end.
            if let similar = info?.similarArtistNames, !similar.isEmpty {
                let library = await FetchAnswer.of("artists for the similar ones", logger: .music) { try await music.allArtists() }
                let libraryNames = Dictionary(
                    (library.value ?? [])
                        .compactMap { a in a.name.map { ($0.lowercased(), a) } },
                    uniquingKeysWith: { a, _ in a })
                guard !Task.isCancelled else { return }
                similarInLibrary = similar.compactMap { libraryNames[$0.lowercased()] }
            }
        }
    }

    /// The artist's own server answers, whichever the device uses.
    private var music: any MusicProvider { AppSession.shared.musicProvider(for: artist.itemId) }

    /// The artist's albums from its own server; a failure says so on the
    /// page and keeps what was shown.
    private func loadAlbums() async {
        switch await FetchAnswer.of("artist albums", logger: .music, { try await music.artistAlbums(artistId: artist.id) }) {
        case .value(let fetched):
            albums = fetched
            albumsFailed = false
        case .failed:
            albumsFailed = albums.isEmpty
        case .cancelled:
            break
        }
        loading = false
    }

    @ViewBuilder
    private var header: some View {
        let bio = strippedBio
        // The artist PAGE renders the library server's own image.
        // The open-source chain never feeds this surface (webImageURL: nil
        // states that), so the web opt-out has nothing to gate here. Routed
        // through the shared policy anyway: ONE decision, one place to change
        // should a server-image switch ever be wanted.
        let headerImage = ArtistImagePolicy.rendered(serverImageURL: info?.imageURL,
                                                     webImageURL: nil, webEnabled: false)
        if headerImage != nil || bio != nil {
            DetailHeader(title: artist.name ?? String(localized: "Unknown Artist")) { _ in
                if let url = headerImage {
                    // Sizing lives on the LOADED image: servers hand out image
                    // URLs even for artists without pictures. An outer frame
                    // held a 180pt hole open in that case.
                    CachedAsyncImage(url: url, useThumbnail: false) { image in
                        image.resizable().aspectRatio(contentMode: .fill)
                            .frame(height: 180)
                            .frame(maxWidth: .infinity)
                            .coverCard()
                            .padding(.horizontal)
                    } placeholder: {
                        // An empty view never appears, and the load starts
                        // with the appearance.
                        Color.clear.frame(height: 1)
                    }
                }
            } lines: {
                EmptyView()
            } facts: {
                if let bio {
                    Text(bio)
                        .font(.subheadline)
                        .foregroundStyle(.groundGrey)
                        .lineLimit(bioExpanded ? nil : 3)
                        .padding(.horizontal)
                        .onTapGesture { withAnimation { bioExpanded.toggle() } }
                }
            }
        }
    }

    /// Server bios often carry HTML fragments and attribution links: plain
    /// text the way a book's description gets it.
    private var strippedBio: String? { htmlPlainTextOrNil(info?.biography) }

    @ViewBuilder
    private var topSongsSection: some View {
        if !topSongs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                // Server topSongs (global charts). Honest label.
                RowHeading.plain("Popular Songs")
                ForEach(Array(topSongs.enumerated()), id: \.element.id) { index, entry in
                    Button {
                        Task { await playerCoordinator.open(item: entry.item) }
                    } label: {
                        HStack(spacing: 12) {
                            Text("\(index + 1)")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.groundGrey)
                                .frame(width: rankWidth, alignment: .trailing)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.item.title).lineLimit(1)
                                if let album = entry.albumName {
                                    Text(album).font(.caption).foregroundStyle(.groundGrey).lineLimit(1)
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
                    // Top songs are queueable. The ONE shared music menu.
                    .musicItemMenu(item: entry.item, playerCoordinator: playerCoordinator)
                }
            }
        }
    }

    @ViewBuilder
    private var similarSection: some View {
        if !similarInLibrary.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                RowHeading.plain("Similar Artists")
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        ForEach(similarInLibrary) { similar in
                            NavigationLink(value: MusicRoute.artist(similar)) {
                                Text(similar.name ?? String(localized: "Unknown Artist"))
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(.quaternary, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }
}

/// List of playlists → the playlist as a playable track list (reusing the album
/// detail view via a `sub:playlist:` item).
struct MusicPlaylistsView: View {
    @Environment(\.itemRouter) private var router
    /// The server's lists, first as the page was opened with them, then as
    /// the server holds them after a rename, a delete or an added title.
    @State private var playlists: [MusicPlaylist]
    @ObservedObject private var maerPlaylists = MaerPlaylists.shared
    @ObservedObject var playerCoordinator: PlayerCoordinator
    /// Who answers for the lists; a witness hands in its own.
    private let source: MusicSource
    @State private var runs = PageRuns()
    /// The switch of the music account the lists belong to.
    @State private var loadedUnder: Int

    init(playlists: [MusicPlaylist], playerCoordinator: PlayerCoordinator, source: MusicSource = .live) {
        _playlists = State(initialValue: playlists)
        _loadedUnder = State(initialValue: source.account())
        self.playerCoordinator = playerCoordinator
        self.source = source
    }

    /// Reads the lists again. Of two rereads at once the newer one decides,
    /// and the lists of another account go before the question.
    private func readAgain() {
        if loadedUnder != source.account() {
            loadedUnder = source.account()
            playlists = []
        }
        let run = runs.reset()
        Task {
            let lists = await Self.reread(playlists, from: source)
            if runs.isCurrent(run) { playlists = lists }
        }
    }

    /// The lists as the server holds them now; a server that does not
    /// answer leaves those shown, one that is not here leaves none.
    static func reread(_ held: [MusicPlaylist], from source: MusicSource) async -> [MusicPlaylist] {
        guard source.reachable() else { return [] }
        let answer = await FetchAnswer.of("playlists after a change", logger: .music) { try await source.playlists() }
        return answer.value.map(PlaylistPresentation.realPlaylists) ?? held
    }

    var body: some View {
        // The server's lists and the Mär lists of the music place in one
        // list, as the row on the music page shows them and the tile counts
        // them; a Mär list carries its capsule, a server list its server's
        // name while two music servers are active.
        List(SharedRows.musicPlaylists(server: playlists, router: router)) { source in
            NavigationLink(value: source.detailRoute) {
                HStack {
                    Text(source.title)
                    if let capsule = source.placeCapsule {
                        OriginCapsule(compact: true, text: capsule, systemImage: nil)
                    }
                    Spacer()
                    // A count the server did not state stays away instead
                    // of reading as an empty list.
                    if let count = source.songCount, count > 0 {
                        Text("\(count)").foregroundStyle(.groundGrey)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Playlists")
        .navigationBarTitleDisplayMode(.inline)
        .barAwareList()
        // Opened before the lists arrived, or after they failed: asked here.
        .task { if playlists.isEmpty { readAgain() } }
        .onReceive(source.changed()) { _ in readAgain() }
        .onMusicSourcesChange { readAgain() }
    }
}
