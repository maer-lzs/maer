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

    /// Puts titles into the queue in their order, before what waits there or
    /// behind it, in one write however many songs they hold. A playlist
    /// without a song says why, as Shuffle does.
    static func add(_ ids: [String], next: Bool, in queue: PlayQueue = .shared, isOnline: Bool,
                    coordinator: PlayerCoordinator? = nil,
                    server: Songs = { await CollectionSongs.serverPool($0) }) async {
        var entries: [String] = []
        for id in ids {
            guard ItemNamespace.isServerPlaylist(id) else { entries.append(id); continue }
            let songs = await CollectionMenuItems.drawn(from: { await server(id) },
                                                        isOnline: isOnline,
                                                        coordinator: coordinator ?? AppSession.shared.playerCoordinator)
            entries += songs.map(\.id)
        }
        if next { queue.playNext(entries) } else { queue.playLast(entries) }
    }

    /// What the queue takes for the tile of an album or a playlist.
    static func pool(for item: LibraryItem, server: Songs = { await CollectionSongs.serverPool($0) }) async -> ShufflePool {
        guard ItemNamespace.isServerPlaylist(item.id) else { return .of([item]) }
        return await server(item.id)
    }
}
