// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI

extension PlaylistHome {
    /// The name of the lists of one home: routines, or playlists as soon as
    /// one of them is none. No list at all is no routine.
    nonisolated static func title(of lists: [MaerPlaylists.Playlist]) -> LocalizedStringKey {
        !lists.isEmpty && lists.allSatisfy(\.isRoutine) ? "Routines" : "Playlists"
    }
}

/// Value-based navigation for the music area. The exact pattern the
/// podcast area uses (see PodcastNavigation). Pushes go through the library's
/// `navigationPath`, so a media-tab tap (which empties that path) pops music
/// sub-pages back to the library root. Music was the last tab still using plain
/// `NavigationLink { destination }` pushes, which are NOT in the path and stayed
/// put. So from an album/artist page the tab bar could not switch library.
///
/// `Hashable` is implemented by hand: the associated values (a library
/// item, artists, playlists) compare and hash by their id, so their types
/// need not be hashable themselves.
enum MusicRoute: Hashable {
    case album(LibraryItem)
    case artist(MusicArtist)
    case artists([MusicArtist])
    case playlists([MusicPlaylist])
    // Musik-Tab-Neuordnung (30.07): the tab's library list pushes whole pages.
    case albums
    case songs
    case downloaded
    // Genre chip grid + one genre's albums/songs.
    case genres
    case genre(MusicGenre)
    /// The SEPARATE free-classical catalog area (never mixed into
    /// the personal library surfaces).
    case archiveMusic(ArchiveMusicArea)
    /// The shellac area exists ONLY as its genre shelves. This page lists
    /// them, there is no undivided view.
    case shellacArea
    /// A catalog title with SEVERAL tracks opens its album page instead of
    /// playing at once. Data-driven rather than per collection: measured,
    /// netlabels carry 4 to 79 tracks and classical 1.
    case catalogAlbum(String)
    /// One playlist, across sources and across the devices.
    case maerPlaylist(String)
    /// Every device list of one home (`PlaylistHome`).
    case maerPlaylists(PlaylistHome)
    /// A shelf row's full page. Recent/newest as a grid. ONE parameterised
    /// page; Home's "Recently Played (Music)" row targets the same .recent
    /// page, so there is no duplicate surface.
    case shelfPage(MusicShelf)
    /// Welle 3: the free-music (Jamendo) full page behind Home's row.
    case freeJamendo
    /// One Jamendo genre shelf (server-paged grid).
    case jamendoShelf(String)
    /// Every Musopen recording on Wikimedia Commons (paged grid).
    case musopen
    /// Every music work of Project Gutenberg (`GutenbergMusic`).
    case gutenbergMusic(classical: Bool)
    /// A genre shelf of an archive music area. The same shape as the Jamendo
    /// shelf, only with the archive query behind it.
    case archiveMusicShelf(area: String, shelf: String)
    /// The full page behind a music area's popular chevron. The same split
    /// as on the catalog pages: the overview is rows, scrolling is a page of
    /// its own. ONE view, two roles.
    case archiveMusicPopular(String)
    /// The songs this person listened to, newest first (`ListenHistoryScreen`).
    case history

    static func == (lhs: MusicRoute, rhs: MusicRoute) -> Bool {
        switch (lhs, rhs) {
        case let (.album(a), .album(b)):         return a.id == b.id
        case let (.artist(a), .artist(b)):       return a.id == b.id
        case let (.artists(a), .artists(b)):     return a.map(\.id) == b.map(\.id)
        case let (.playlists(a), .playlists(b)): return a.map(\.id) == b.map(\.id)
        case (.albums, .albums), (.songs, .songs), (.downloaded, .downloaded),
             (.genres, .genres), (.shellacArea, .shellacArea),
             (.freeJamendo, .freeJamendo), (.history, .history), (.musopen, .musopen),
             (.gutenbergMusic(true), .gutenbergMusic(true)), (.gutenbergMusic(false), .gutenbergMusic(false)):
            return true
        case let (.jamendoShelf(a), .jamendoShelf(b)): return a == b
        case let (.archiveMusicShelf(a1, s1), .archiveMusicShelf(a2, s2)):
            return a1 == a2 && s1 == s2
        case let (.archiveMusicPopular(a), .archiveMusicPopular(b)): return a == b
        case let (.archiveMusic(a), .archiveMusic(b)): return a == b
        case let (.catalogAlbum(a), .catalogAlbum(b)): return a == b
        case let (.maerPlaylist(a), .maerPlaylist(b)): return a == b
        case let (.maerPlaylists(a), .maerPlaylists(b)): return a == b
        case let (.shelfPage(a), .shelfPage(b)): return a == b
        case let (.genre(a), .genre(b)):         return a.name == b.name
        default:                                 return false
        }
    }

    func hash(into hasher: inout Hasher) {
        switch self {
        case .album(let i):     hasher.combine(0); hasher.combine(i.id)
        case .artist(let a):    hasher.combine(1); hasher.combine(a.id)
        case .artists(let a):   hasher.combine(2); hasher.combine(a.map(\.id))
        case .playlists(let p): hasher.combine(3); hasher.combine(p.map(\.id))
        case .albums:           hasher.combine(4)
        case .songs:            hasher.combine(5)
        case .downloaded:       hasher.combine(6)
        case .genres:           hasher.combine(7)
        case .genre(let g):     hasher.combine(8); hasher.combine(g.name)
        case .archiveMusic(let a): hasher.combine(9); hasher.combine(a.key)
        case .shellacArea:      hasher.combine(14)
        case .catalogAlbum(let id): hasher.combine(15); hasher.combine(id)
        case .maerPlaylist(let id): hasher.combine(16); hasher.combine(id)
        case .maerPlaylists(let home): hasher.combine(20); hasher.combine(home)
        case .shelfPage(let s): hasher.combine(10); hasher.combine(String(describing: s))
        case .freeJamendo:      hasher.combine(11)
        case .jamendoShelf(let k): hasher.combine(13); hasher.combine(k)
        case .archiveMusicShelf(let a, let sh):
            hasher.combine(17); hasher.combine(a); hasher.combine(sh)
        case .archiveMusicPopular(let a): hasher.combine(18); hasher.combine(a)
        case .history:          hasher.combine(19)
        case .musopen:          hasher.combine(21)
        case .gutenbergMusic(let c): hasher.combine(22); hasher.combine(c)
        }
    }

    /// Locale-independent handle for the UI-test harness (the visible labels are
    /// localized, e.g. "Künstler").
    var accessibilityId: String {
        switch self {
        case .album:     return "music-route-album"
        case .artist:    return "music-route-artist"
        case .artists:   return "music-route-artists"
        case .playlists: return "music-route-playlists"
        case .albums:     return "music-route-albums"
        case .songs:      return "music-route-songs"
        case .downloaded: return "music-route-downloaded"
        case .genres:     return "music-route-genres"
        case .genre:      return "music-route-genre"
        case .archiveMusic(let a): return a.routeIdentifier
        case .shellacArea: return "music-route-shellac-area"
        case .catalogAlbum: return "music-route-catalog-album"
        case .maerPlaylist: return "music-route-maer-playlist"
        case .maerPlaylists(let home): return "music-route-maer-playlists-\(home.rawValue)"
        case .shelfPage(let s): return "music-route-shelf-\(String(describing: s))"
        case .freeJamendo: return "music-route-free-jamendo"
        case .jamendoShelf: return "music-route-jamendo-shelf"
        case .archiveMusicShelf: return "music-route-archive-music-shelf"
        case .archiveMusicPopular: return "music-route-archive-music-popular"
        case .history: return "music-route-history"
        case .musopen: return "music-route-musopen"
        case .gutenbergMusic: return "music-route-gutenberg-music"
        }
    }
}

/// One entry of the music tab's own library: what its tile shows and where
/// it leads. The search deck shows the same six (`SearchDeckTiles`).
struct MusicLibraryEntry {
    let title: String
    let systemImage: String
    let count: Int?
    let route: MusicRoute

    /// The entries in their order. A count stands only where it is known:
    /// none for the artists and the albums until they are loaded, none for
    /// songs and genres. `playlistCount` is handed in apart from the list:
    /// it counts the lists on the devices too.
    static func all(artists: [MusicArtist], albumCount: Int?, playlists: [MusicPlaylist], playlistCount: Int,
                    downloaded: Int) -> [MusicLibraryEntry] {
        // No free shelf here: the deck is
        // the way into the OWN library, and one of ten Archive shelves sat
        // in it as a seventh entry. The shelves stay fully reachable through
        // the "Old Records" row of the tab.
        [
            MusicLibraryEntry(title: String(localized: "Artists"), systemImage: "music.mic", count: artists.isEmpty ? nil : artists.count,
                              route: .artists(artists)),
            MusicLibraryEntry(title: String(localized: "Albums"), systemImage: "square.stack.fill", count: albumCount == 0 ? nil : albumCount,
                              route: .albums),
            MusicLibraryEntry(title: String(localized: "Songs"), systemImage: "music.note", count: nil, route: .songs),
            MusicLibraryEntry(title: String(localized: "Playlists"), systemImage: "music.note.list",
                              count: playlistCount,
                              route: .playlists(playlists)),
            MusicLibraryEntry(title: String(localized: "Genres"), systemImage: "guitars", count: nil, route: .genres),
            MusicLibraryEntry(title: String(localized: "Downloads list"), systemImage: "arrow.down.circle", count: downloaded, route: .downloaded),
        ]
    }
}

/// Push callback for a music route from a button-based tile (MediaTile uses
/// an onTap closure, not a NavigationLink). Set on the NavigationStack itself
/// by LibraryView, like `pushPodcastRoute`, so pushed views inherit it.
nonisolated struct PushMusicRouteKey: EnvironmentKey {
    static var defaultValue: KeyedAction<MusicRoute> { .none }
}

extension EnvironmentValues {
    var pushMusicRoute: KeyedAction<MusicRoute> {
        get { self[PushMusicRouteKey.self] }
        set { self[PushMusicRouteKey.self] = newValue }
    }
}

/// A light library item pointing at a playlist (the detail view loads its
/// tracks via `fetchItemDetail`). Shared by the playlist list and the card row.
@MainActor
func playlistLibraryItem(_ playlist: MusicPlaylist) -> LibraryItem {
    LibraryItem(
        id: playlist.itemId,
        media: LibraryItemMedia(
            metadata: LibraryItemMetadata(
                title: playlist.name, authorName: nil, narratorName: nil,
                seriesName: nil, genres: nil, publishedYear: nil, description: nil),
            duration: playlist.duration, chapters: nil, tracks: nil),
        addedAt: nil)
}

extension View {
    /// Registers the music destinations on the enclosing NavigationStack. Attach
    /// once on the stack ROOT (LibraryView), like the podcast destinations. The
    /// Home tab shows music tiles too, so the registration must always be present.
    func musicNavigationDestinations(playerCoordinator: PlayerCoordinator) -> some View {
        navigationDestination(for: MusicRoute.self) { $0.page(playerCoordinator: playerCoordinator) }
    }
}

extension MusicRoute {
    /// The page this route opens.
    @MainActor @ViewBuilder
    func page(playerCoordinator: PlayerCoordinator) -> some View {
        switch self {
        case .album(let item):
            MusicAlbumView(item: item, playerCoordinator: playerCoordinator)
        case .artist(let artist):
            MusicArtistView(artist: artist, playerCoordinator: playerCoordinator)
        case .artists(let artists):
            MusicArtistsView(artists: artists, playerCoordinator: playerCoordinator)
        case .playlists(let playlists):
            MusicPlaylistsView(playlists: playlists, playerCoordinator: playerCoordinator)
        case .albums:
            MusicAlbumsPage(playerCoordinator: playerCoordinator)
        case .songs:
            MusicSongsPage(playerCoordinator: playerCoordinator)
        case .downloaded:
            MusicDownloadedPage(playerCoordinator: playerCoordinator)
        case .genres:
            MusicGenresPage()
        case .genre(let genre):
            MusicGenreDetailPage(genre: genre, playerCoordinator: playerCoordinator)
        case .archiveMusic(let area):
            ArchiveMusicPage(area: area, playerCoordinator: playerCoordinator)
        case .shellacArea:
            ShellacShelvesPage(playerCoordinator: playerCoordinator)
        case .maerPlaylist(let id):
            MaerPlaylistPage(playlistId: id, playerCoordinator: playerCoordinator)
        case .maerPlaylists(let home):
            MaerPlaylistsPage(home: home, playerCoordinator: playerCoordinator)
        case .catalogAlbum(let id):
            ArchiveSeriesPage(itemId: id, flavor: .album,
                              playerCoordinator: playerCoordinator)
        case .jamendoShelf(let key):
            JamendoShelfPage(shelfKey: key, playerCoordinator: playerCoordinator)
        case .musopen:
            MusopenPage(playerCoordinator: playerCoordinator)
        case .gutenbergMusic(let classical):
            GutenbergMusicPage(playerCoordinator: playerCoordinator, stockService: CatalogStockService.shared,
                               classical: classical)
        case .archiveMusicShelf(let areaKey, let shelfKey):
            ArchiveMusicShelfPage(areaKey: areaKey, shelfKey: shelfKey,
                                  playerCoordinator: playerCoordinator)
        case .archiveMusicPopular(let areaKey):
            // The SAME view without the shelves. The full page is not a
            // second page but the same one in its second role.
            if let area = ArchiveMusicCatalog.all.first(where: { $0.key == areaKey }) {
                ArchiveMusicPage(area: area.withoutGenreShelves,
                                 playerCoordinator: playerCoordinator)
            }
        case .shelfPage(let shelf):
            MusicShelfPage(shelf: shelf, playerCoordinator: playerCoordinator)
        case .freeJamendo:
            FreeJamendoPage(playerCoordinator: playerCoordinator)
        case .history:
            ListenHistoryScreen(family: .music)
        }
    }
}
