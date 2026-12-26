// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// How a title a person taps comes into Up Next: as its one entry.
@MainActor
enum UpNextDoor {
    typealias Songs = (_ playlistId: String) async -> ShufflePool
    typealias Stored = (_ playlistId: String) -> LibraryItemDetail?

    /// Puts titles into the queue in their order, before what waits there or
    /// behind it.
    static func add(_ ids: [String], next: Bool, in queue: PlayQueue, isOnline: Bool, coordinator: PlayerCoordinator?,
                    server: Songs, stored: Stored) async {
        if next {
            for id in ids.reversed() { queue.playNext(id) }
        } else {
            for id in ids { queue.playLast(id) }
        }
    }

    /// What the queue takes for the tile of an album or a playlist.
    static func pool(for item: LibraryItem, server: Songs, stored: Stored) async -> ShufflePool { .of([item]) }
}
