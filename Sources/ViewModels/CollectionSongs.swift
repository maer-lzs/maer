// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The songs of a server album as single playable items, below the views:
/// what the long-press Shuffle of an album tile draws from
/// (`CollectionMenuItems`). A catalogue album's songs come from the music
/// loader (`ArchiveMusicLoader.albumSongs`). The tiles only hand the answer on.
@MainActor
enum CollectionSongs {
    typealias Stored = (_ collectionId: String) -> LibraryItemDetail?

    /// A server album's songs, from its own server.
    static func server(_ itemId: String, from source: (any MusicProvider)? = nil) async -> [LibraryItem] {
        await (source ?? AppSession.shared.musicProvider(for: itemId)).songItems(forItemId: itemId)
    }

    /// The same songs as a pool, with why it is empty when it is; when the
    /// server does not give them, those of the collection's download on this
    /// device. Shuffle, Up Next and the lists on the device all ask here.
    /// Its own note per fetch: two fetches of one album at once no longer
    /// take each other's failure.
    static func serverPool(_ itemId: String, from source: (any MusicProvider)? = nil,
                           stored: Stored = { CollectionSongs.downloaded($0) }) async -> ShufflePool {
        let note = MusicSongsFailure.Note()
        let songs = await MusicSongsFailure.$note.withValue(note) { await server(itemId, from: source) }
        let pool = ShufflePool.server(songs, failed: note.failed)
        guard case .unavailable = pool, let kept = stored(itemId) else { return pool }
        let held = Self.songs(of: kept, in: itemId)
        return held.isEmpty ? pool : .of(held)
    }

    /// The songs a kept detail names, each as its server's own title.
    nonisolated static func songs(of detail: LibraryItemDetail, in itemId: String) -> [LibraryItem] {
        guard let namespace = ItemNamespace.songHolderNamespace(itemId) else { return [] }
        let chapters = detail.media.chapters ?? []
        return (detail.media.tracks ?? []).enumerated().map { place, track in
            LibraryItem(id: ItemNamespace.serverSongId(namespace: namespace, rawId: track.contentUrl),
                        media: LibraryItemMedia(
                            metadata: LibraryItemMetadata(
                                title: chapters.indices.contains(place) ? chapters[place].title : nil, authorName: nil,
                                narratorName: nil, seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                            duration: track.duration, chapters: nil, tracks: nil),
                        addedAt: nil)
        }
    }

    /// The kept detail of an album or a playlist that lies whole on this
    /// device: its songs play from there one by one (`SongInDownload`).
    static func downloaded(_ id: String) -> LibraryItemDetail? {
        guard DownloadManager.shared.isDownloaded(itemId: id) else { return nil }
        return DownloadManager.shared.loadCachedDetail(forItemId: id)
    }
}
