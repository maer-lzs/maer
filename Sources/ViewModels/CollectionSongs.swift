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

    /// The same songs as a shuffle's pool, with why it is empty when it is.
    /// Its own note per fetch: two fetches of one album at once no longer
    /// take each other's failure.
    static func serverPool(_ itemId: String, from source: (any MusicProvider)? = nil,
                           stored: Stored = { UpNextDoor.downloaded($0) }) async -> ShufflePool {
        let note = MusicSongsFailure.Note()
        let songs = await MusicSongsFailure.$note.withValue(note) { await server(itemId, from: source) }
        return .server(songs, failed: note.failed)
    }
}
