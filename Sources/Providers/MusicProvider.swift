// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// What kind of music item an item id denotes (provider-namespaced ids stay
/// opaque to the UI. It asks the provider instead of parsing prefixes).
/// `nonisolated` because the pure playlist rules switch on it off the main
/// actor. It is a plain value, the isolation would be an accident of the
/// project default.
nonisolated enum MusicItemKind {
    case album, playlist, song, artist
}

/// The one log line of a server whose songs did not come
/// (`songItems(forItemId:)`): the caller then holds no songs and says so to
/// the listener. A cancelled ask says nothing.
nonisolated enum MusicSongsFailure {
    /// No client was there to ask: a failure too, never an empty answer.
    @MainActor static func notAsked(itemId: String) {
        log(itemId: itemId, URLError(.userAuthenticationRequired))
    }

    /// The failure goes into the note of the fetch running in this task
    /// (`ShufflePool.server(_:failed:)` reads it). One mark per album,
    /// shared by every fetch of it, let two fetches at once take each
    /// other's mark.
    @MainActor static func log(itemId: String, _ error: Error) {
        guard !error.isCancellation else { return }
        Logger.music.error("MUSIC songItems failed item=\(itemId, privacy: .private(mask: .hash)): \(FailureReason.of(error), privacy: .public)")
        note?.failed = true
    }

    /// The note of one fetch, held by its task.
    @MainActor final class Note {
        var failed = false
    }

    /// The note of the fetch running in this task.
    @TaskLocal static var note: Note?
}

/// The capability surface the MUSIC UI talks to: exactly what the music
/// surface uses, as a protocol, so the views and view models depend on
/// `AppSession.shared.musicProvider` instead of a concrete server type. The
/// Subsonic and Jellyfin providers and their union conform. What a
/// provider cannot do is hidden via the established `capabilities` /
/// `isAvailable` pattern, not via `if provider is X` branches.
///
/// The protocol speaks the NEUTRAL domain types (`MusicArtist`,
/// `MusicPlaylist`, `MusicArtistInfo`, `MusicAlbumInfo`, `MusicTopSong`,
/// `SongLyrics`, `LibraryItem`). The `Subsonic*` Decodables are wire DTOs
/// internal to their provider, which maps at its boundary (anti-corruption).
/// Shelves speak the neutral `MusicShelf` enum. No provider vocabulary
/// remains in any signature.
@MainActor
protocol MusicProvider: AudioProvider {
    /// Fires after a successful library sync. The mounted Music tab re-runs
    /// its load path on this signal.
    var librarySynced: PassthroughSubject<Void, Never> { get }

    /// Re-check credentials/config and reconnect silently when the
    /// source SHOULD be active but currently is not (scenePhase revalidation).
    func reconnectIfNeeded()

    /// The provider ids of the sources that did not answer the last list
    /// question. Only a union of several sources has any; one server
    /// reports its failure by throwing.
    var failedSources: [String] { get }
    /// The provider ids of the sources behind this provider.
    var sourceIds: [String] { get }
    /// The name a person knows each source behind this provider by, per
    /// provider id (`MusicSourceName`): the capsule and the failure
    /// sentence read it.
    var sourceNames: [String: String] { get }

    // MARK: Albums
    func albumShelf(shelf: MusicShelf, size: Int) async throws -> [LibraryItem]
    /// A page of the album catalog, with how many the server sent
    /// (`MusicPage.received`): the next page starts behind what came.
    func albumPage(sort: MusicSortOption, offset: Int, size: Int) async throws -> MusicPage<LibraryItem>
    func albumInfo(itemId: String) async -> MusicAlbumInfo?
    /// The album a song belongs to, asked of the server (a song id carries
    /// no album). Nil when the server knows the song without an album, or
    /// does not know it; throws when the server could not be asked.
    func album(ofSong songItemId: String) async throws -> LibraryItem?

    // MARK: Artists
    func allArtists() async throws -> [MusicArtist]
    func artistAlbums(artistId: String) async throws -> [LibraryItem]
    /// Resolve an artist surfaced earlier (search/browse cache).
    func artist(forId id: String) -> MusicArtist?
    /// Cache a browsed artist so the shared artist route resolves it.
    func cacheSearchedArtist(_ artist: MusicArtist)
    func artistInfo(artistId: String) async -> MusicArtistInfo?
    /// Top songs by ARTIST ID. The id is the stable identity, the name is
    /// display; a provider is never addressed via display text.
    func topSongs(artistId: String, count: Int) async -> [MusicTopSong]

    /// A page of the whole song library (music tab "Titles" list), in the
    /// order `SongOrder` gives for `sort`, the same orders as the album grid.
    func songPage(offset: Int, size: Int, sort: MusicSortOption) async throws -> MusicPage<MusicTopSong>
    /// When a song list kept on the device was last loaded whole, or nil
    /// when the songs come from the server as asked.
    var songListWholeAt: Date? { get }

    // MARK: Genres
    /// The server's genres (counts optional. A provider without counters
    /// ships nil and the page sorts alphabetically).
    func genres() async throws -> [MusicGenre]
    /// Albums of ONE genre (paged). The next page starts behind what came.
    func genreAlbums(genre: String, offset: Int, size: Int) async throws -> MusicPage<LibraryItem>
    /// Songs of ONE genre (paged). The next page starts behind what came.
    func genreSongs(genre: String, offset: Int, size: Int) async throws -> MusicPage<MusicTopSong>

    /// Per-track play counts of the LAST detail fetch for this item.
    /// Basis for the client-side album/playlist "Top Songs" section (empty
    /// when the server ships no counts; the section then hides silently).
    func trackPlayCounts(forItemId itemId: String) -> [Int?]

    // MARK: Playlists
    func allPlaylists() async throws -> [MusicPlaylist]
    /// Create a server playlist; returns its namespaced item id when the
    /// server echoed it, else nil (the caller re-fetches). Without a client
    /// nothing was made: it throws.
    func createPlaylist(name: String) async throws -> String?
    func addSongs(_ songIds: [String], toPlaylistItemId playlistItemId: String) async throws
    /// Rename/remove/delete. Playlist basics; server truth: callers reload
    /// after every mutation.
    func renamePlaylist(itemId: String, newName: String) async throws
    /// Index-based removal (positions in the current order. Subsonic
    /// semantics; ONE call carries all indices).
    func removeSongs(at indices: [Int], fromPlaylistItemId playlistItemId: String) async throws
    func deletePlaylist(itemId: String) async throws
    /// The provider song ids an item contributes when added to a playlist.
    func songIds(forItemId itemId: String) async -> [String]
    /// The provider song id for one track row of an album/playlist item.
    func songId(forItemId itemId: String, trackIndex: Int) async -> String?
    /// Up to 4 distinct album cover-art ids for the 2×2 playlist mosaic.
    func playlistMosaicCoverIDs(forItemId itemId: String) async -> [String]
    /// The playlist's per-song artist names (raw, one per track.
    /// The pure `PlaylistPresentation.topArtists` ranks them); [] when the
    /// provider has no artist data (the card line then stays away).
    func playlistArtistNames(forItemId itemId: String) async -> [String]

    // MARK: Covers
    /// Cover URL for a provider cover-art id (mosaic tiles. Not item ids).
    func coverURL(coverArtId: String, size: Int) -> URL?

    // MARK: Shuffle / queue material
    /// The item's songs as individual playable items (shuffled via Up Next).
    func songItems(forItemId itemId: String) async -> [LibraryItem]
    /// Random pool across the whole library for library-wide shuffle.
    func shuffleLibrarySongItems(limit: Int) async -> [LibraryItem]

    // MARK: Lyrics
    /// The best lyrics variant for a song (synced preferred), already in the
    /// app's `SongLyrics` shape; nil when the provider/server has none. A
    /// server that did not answer throws.
    func lyrics(songId: String) async throws -> SongLyrics?

    // MARK: Favorites
    /// Whether the album is a favourite on its server; nil when the server's
    /// favourites could not be read.
    func isStarred(itemId: String) async -> Bool?
    /// Sets the album's favorite state on the server; throws when the server
    /// did not take it, and the cached state then stays as it was.
    func setStar(itemId: String, starred: Bool) async throws

    // MARK: Item cache
    /// Best-effort id → item resolution from the session cache.
    func libraryItem(forId itemId: String) -> LibraryItem?
    /// The album items this session has cached (offline browse deck).
    var cachedAlbumItems: [LibraryItem] { get }

    // MARK: Id namespace (the UI never parses provider prefixes itself)
    nonisolated func owns(itemId: String) -> Bool
    nonisolated func kind(of itemId: String) -> MusicItemKind?
    nonisolated func itemId(playlistId: String) -> String
    nonisolated func itemId(songId: String) -> String
    nonisolated func itemId(artistId: String) -> String
    nonisolated func artistId(fromItemId itemId: String) -> String?
}

/// Call-site conveniences mirroring the previous default arguments.
extension MusicProvider {
    var songListWholeAt: Date? { nil }
    var failedSources: [String] { [] }
    var sourceIds: [String] { [providerId] }
    var sourceNames: [String: String] {
        [providerId: MusicSourceName.name(providerId: providerId, reportedType: nil)]
    }

    func albumShelf(shelf: MusicShelf) async throws -> [LibraryItem] {
        try await albumShelf(shelf: shelf, size: 20)
    }
    func topSongs(artistId: String) async -> [MusicTopSong] {
        await topSongs(artistId: artistId, count: 10)
    }
    func coverURL(coverArtId: String) -> URL? {
        coverURL(coverArtId: coverArtId, size: 300)
    }
    func shuffleLibrarySongItems() async -> [LibraryItem] {
        await shuffleLibrarySongItems(limit: 100)
    }
}
