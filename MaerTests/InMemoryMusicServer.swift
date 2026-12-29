// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Combine
import Foundation
@testable import Maer

/// A music server in memory: it keeps the lists it is given and answers
/// them afterwards, and a list it is told to refuse throws as a server that
/// answers an error does.
@MainActor
final class InMemoryMusicServer: MusicProvider {
    struct List: Equatable {
        var name: String
        var songs: [String]
    }

    enum Call: Hashable { case create, add, rename, remove, delete, artists, playlists, star, progress, songs }

    /// The source its ids name: `sub` or `jf`.
    nonisolated let prefix: String
    init(prefix: String = "sub") { self.prefix = prefix }

    var lists: [String: List] = [:]
    /// The songs of a title, by its item id.
    var songs: [String: [LibraryItem]] = [:]
    var artists: [MusicArtist] = []
    var starred: Set<String> = []
    var progress: [String: BookProgress] = [:]
    /// The calls this server refuses.
    var refuses: Set<Call> = []
    /// The answer of a refused call.
    var refusal: any Error = SubsonicClient.SubsonicError.http(503)
    /// Whether a create answers the new list; older servers only say it worked.
    var namesNewLists = true
    /// Runs inside a create, before its answer.
    var whileCreating: (() -> Void)?
    private(set) var calls: [Call] = []
    let librarySynced = PassthroughSubject<Void, Never>()

    private func take(_ call: Call) throws {
        calls.append(call)
        if refuses.contains(call) { throw refusal }
    }

    static func song(_ id: String, _ title: String, artist: String? = nil) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(
            metadata: LibraryItemMetadata(title: title, authorName: artist, narratorName: nil, seriesName: nil,
                                          genres: nil, publishedYear: nil, description: nil),
            duration: 200, chapters: nil, tracks: nil), addedAt: nil)
    }

    // MARK: Playlists
    func allPlaylists() async throws -> [MusicPlaylist] {
        try take(.playlists)
        return lists.map { MusicPlaylist(id: $0.key, itemId: itemId(playlistId: $0.key), name: $0.value.name,
                                         songCount: $0.value.songs.count, duration: nil, changedAt: nil) }
    }
    func createPlaylist(name: String) async throws -> String? {
        whileCreating?()
        try take(.create)
        let id = "list-\(lists.count + 1)"
        lists[id] = List(name: name, songs: [])
        return namesNewLists ? itemId(playlistId: id) : nil
    }
    private func rawId(_ itemId: String) -> String { String(itemId.dropFirst("\(prefix):playlist:".count)) }
    func addSongs(_ songIds: [String], toPlaylistItemId playlistItemId: String) async throws {
        try take(.add)
        lists[rawId(playlistItemId)]?.songs += songIds
    }
    func renamePlaylist(itemId: String, newName: String) async throws {
        try take(.rename)
        lists[rawId(itemId)]?.name = newName
    }
    func removeSongs(at indices: [Int], fromPlaylistItemId playlistItemId: String) async throws {
        try take(.remove)
        for index in indices.sorted(by: >) { lists[rawId(playlistItemId)]?.songs.remove(at: index) }
    }
    func deletePlaylist(itemId: String) async throws {
        try take(.delete)
        lists[rawId(itemId)] = nil
    }
    func songIds(forItemId itemId: String) async -> [String] { (songs[itemId] ?? []).map(\.id) }
    func songId(forItemId itemId: String, trackIndex: Int) async -> String? {
        let held = songs[itemId] ?? []
        return held.indices.contains(trackIndex) ? held[trackIndex].id : nil
    }
    func songItems(forItemId itemId: String) async -> [LibraryItem] {
        guard !refuses.contains(.songs) else {
            MusicSongsFailure.log(itemId: itemId, refusal)
            return []
        }
        return songs[itemId] ?? []
    }
    func shuffleLibrarySongItems(limit: Int) async -> [LibraryItem] { Array(songs.values.flatMap { $0 }.prefix(limit)) }
    func playlistMosaicCoverIDs(forItemId itemId: String) async -> [String] { [] }
    func playlistArtistNames(forItemId itemId: String) async -> [String] { (songs[itemId] ?? []).compactMap(\.author) }

    // MARK: Library
    func reconnectIfNeeded() {}
    func albumShelf(shelf: MusicShelf, size: Int) async throws -> [LibraryItem] { [] }
    func albumPage(sort: MusicSortOption, offset: Int, size: Int) async throws -> MusicPage<LibraryItem> { MusicPage([]) }
    func albumInfo(itemId: String) async -> MusicAlbumInfo? { nil }
    func album(ofSong songItemId: String) async throws -> LibraryItem? { nil }
    func allArtists() async throws -> [MusicArtist] {
        try take(.artists)
        return artists
    }
    func artistAlbums(artistId: String) async throws -> [LibraryItem] { [] }
    func artist(forId id: String) -> MusicArtist? { artists.first { $0.id == id } }
    func cacheSearchedArtist(_ artist: MusicArtist) {}
    func artistInfo(artistId: String) async -> MusicArtistInfo? { nil }
    func topSongs(artistId: String, count: Int) async -> [MusicTopSong] { [] }
    func songPage(offset: Int, size: Int, sort: MusicSortOption) async throws -> MusicPage<MusicTopSong> { MusicPage([]) }
    func genres() async throws -> [MusicGenre] { [] }
    func genreAlbums(genre: String, offset: Int, size: Int) async throws -> MusicPage<LibraryItem> { [] }
    func genreSongs(genre: String, offset: Int, size: Int) async throws -> MusicPage<MusicTopSong> { [] }
    func trackPlayCounts(forItemId itemId: String) -> [Int?] { [] }
    func coverURL(coverArtId: String, size: Int) -> URL? { nil }
    func lyrics(songId: String) async -> SongLyrics? { nil }
    func isStarred(itemId: String) async -> Bool? { starred.contains(itemId) }
    func setStar(itemId: String, starred isOn: Bool) async throws {
        try take(.star)
        if isOn { starred.insert(itemId) } else { starred.remove(itemId) }
    }
    func libraryItem(forId itemId: String) -> LibraryItem? { nil }
    var cachedAlbumItems: [LibraryItem] { [] }

    // MARK: Ids
    nonisolated func owns(itemId: String) -> Bool { itemId.hasPrefix("\(prefix):") }
    nonisolated func kind(of itemId: String) -> MusicItemKind? {
        if itemId.hasPrefix("\(prefix):playlist:") { return .playlist }
        if itemId.hasPrefix("\(prefix):song:") { return .song }
        if itemId.hasPrefix("\(prefix):artist:") { return .artist }
        return itemId.hasPrefix("\(prefix):album:") ? .album : nil
    }
    nonisolated func itemId(playlistId: String) -> String { "\(prefix):playlist:\(playlistId)" }
    nonisolated func itemId(songId: String) -> String { "\(prefix):song:\(songId)" }
    nonisolated func itemId(artistId: String) -> String { "\(prefix):artist:\(artistId)" }
    nonisolated func artistId(fromItemId itemId: String) -> String? {
        itemId.hasPrefix("\(prefix):artist:") ? String(itemId.dropFirst("\(prefix):artist:".count)) : nil
    }

    // MARK: AudioProvider
    var providerId: String { prefix }
    var keepsMarksOnDevice: Bool { false }
    var capabilities: ProviderCapabilities { [.passwordLogin, .remoteSearch, .downloadable] }
    var isAvailable: Bool { true }
    var streamAuthHeaders: [String: String] { [:] }
    func fetchLibraries() async throws -> [ABSLibrary] { [] }
    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw SubsonicClient.SubsonicError.http(404) }
    func coverURL(forItemId itemId: String) -> URL? { nil }
    func streamURL(forContentPath contentPath: String) -> URL? { nil }
    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}
    func fetchAllProgress() async throws -> [String: BookProgress] {
        try take(.progress)
        return progress
    }
    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
}
#endif
