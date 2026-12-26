// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// How a title a person taps comes into Up Next, from whatever surface it
/// stands on: a playlist of the music server as its single songs, anything
/// else (a song, an album, a book, an episode) as its one entry. An entry
/// that names a whole playlist may still lie in the queue and plays as
/// before; none joins it.
@MainActor
enum UpNextDoor {
    typealias Songs = (_ playlistId: String) async -> ShufflePool
    typealias Stored = (_ playlistId: String) -> LibraryItemDetail?

    /// Puts titles into the queue in their order, before what waits there or
    /// behind it, in one write however many songs they hold. A playlist
    /// without a song says why, as Shuffle does.
    static func add(_ ids: [String], next: Bool, in queue: PlayQueue = .shared, isOnline: Bool,
                    coordinator: PlayerCoordinator? = nil,
                    server: Songs = { await CollectionSongs.serverPool($0) },
                    stored: Stored = { UpNextDoor.downloaded($0) }) async {
        var entries: [String] = []
        for id in ids {
            guard ItemNamespace.isServerPlaylist(id) else { entries.append(id); continue }
            let songs = await CollectionMenuItems.drawn(from: { await playlist(id, server: server, stored: stored) },
                                                        isOnline: isOnline,
                                                        coordinator: coordinator ?? AppSession.shared.playerCoordinator)
            entries += songs.map(\.id)
        }
        if next { queue.playNext(entries) } else { queue.playLast(entries) }
    }

    /// What the queue takes for the tile of an album or a playlist.
    static func pool(for item: LibraryItem, server: Songs = { await CollectionSongs.serverPool($0) },
                     stored: Stored = { UpNextDoor.downloaded($0) }) async -> ShufflePool {
        guard ItemNamespace.isServerPlaylist(item.id) else { return .of([item]) }
        return await playlist(item.id, server: server, stored: stored)
    }

    /// The songs of a server playlist as they stand now; when the server
    /// does not give them, those of its download on this device.
    static func playlist(_ id: String, server: Songs, stored: Stored = { UpNextDoor.downloaded($0) }) async -> ShufflePool {
        let pool = await server(id)
        guard case .unavailable = pool, let detail = stored(id),
              let namespace = ItemNamespace.songHolderNamespace(id) else { return pool }
        let chapters = detail.media.chapters ?? []
        let songs = (detail.media.tracks ?? []).enumerated().map { place, track in
            LibraryItem(id: ItemNamespace.serverSongId(namespace: namespace, rawId: track.contentUrl),
                        media: LibraryItemMedia(
                            metadata: LibraryItemMetadata(
                                title: chapters.indices.contains(place) ? chapters[place].title : nil, authorName: nil,
                                narratorName: nil, seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                            duration: track.duration, chapters: nil, tracks: nil),
                        addedAt: nil)
        }
        return songs.isEmpty ? pool : .of(songs)
    }

    /// The kept detail of a playlist that lies whole on this device: its
    /// songs play from there one by one (`SongInDownload`).
    static func downloaded(_ id: String) -> LibraryItemDetail? {
        guard DownloadManager.shared.isDownloaded(itemId: id) else { return nil }
        return DownloadManager.shared.loadCachedDetail(forItemId: id)
    }
}
