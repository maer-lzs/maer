// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The album favourites of a music server: read once into a set, asked
/// again after a failed read, and the set follows only what the server took.
/// An answer that arrives after a change of account changes nothing: the set
/// is the next account's by then.
@MainActor
protocol AlbumFavourites: AnyObject {
    /// The favourite albums as far as this run read them; nil while unread.
    var albumFavouriteSet: Set<String>? { get set }
    /// The word of the log line (`JELLYFIN favorite`, `SUBSONIC starred`).
    var albumFavouriteLogName: String { get }
    /// The album of an item id; nil for an item that is no album.
    func albumFavouriteId(of itemId: String) -> String?
    /// The favourite albums on the server; nil without a client.
    func fetchAlbumFavourites() async throws -> Set<String>?
    /// Sets an album's favourite state on the server.
    func sendAlbumFavourite(albumId: String, on: Bool) async throws
    /// The failure of a write without a client or without an album.
    var albumFavouriteUnavailable: Error { get }
}

extension AlbumFavourites {
    /// Nil while the favourites were not read: that is no "no".
    func albumIsFavourite(itemId: String) async -> Bool? {
        guard let albumId = albumFavouriteId(of: itemId) else { return false }
        if albumFavouriteSet == nil {
            let account = MusicAccountSwitch.stored(for: itemId)
            // A failed fetch leaves the set unknown, and the next call asks
            // again; an empty set would count as loaded and every page would
            // say "not starred" until the next start.
            do {
                if let read = try await fetchAlbumFavourites(),
                   !MusicAccountSwitch.isLeft(account, now: MusicAccountSwitch.stored(for: itemId)) { albumFavouriteSet = read }
            } catch {
                Logger.music.notice("\(self.albumFavouriteLogName, privacy: .public) albums not read, asked again next time: \(FailureReason.of(error), privacy: .public)")
            }
        }
        return albumFavouriteSet?.contains(albumId)
    }

    func setAlbumFavourite(itemId: String, on: Bool) async throws {
        guard let albumId = albumFavouriteId(of: itemId) else { throw albumFavouriteUnavailable }
        let account = MusicAccountSwitch.stored(for: itemId)
        try await sendAlbumFavourite(albumId: albumId, on: on)
        guard !MusicAccountSwitch.isLeft(account, now: MusicAccountSwitch.stored(for: itemId)) else { return }
        if on { albumFavouriteSet?.insert(albumId) } else { albumFavouriteSet?.remove(albumId) }
    }
}
