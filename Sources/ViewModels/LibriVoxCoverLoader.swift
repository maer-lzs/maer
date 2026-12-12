// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The hi-res cover behind a LibriVox book, below the views. One light tag
/// scan of the book's feed (`itunes:image`, no full feed parse). It was a
/// network question the catalogue's register asked on behalf of a view; the
/// register now only answers what it holds, and this loader asks the net.
@MainActor
enum LibriVoxCoverLoader {
    /// Resolved per session, a feed without an image too, so it is fetched
    /// only once; a failed fetch is not remembered.
    private static var resolved: [String: URL?] = [:]

    /// The hi-res cover, or nil (callers keep the archive thumb). A failure
    /// stays silent by design and is logged. `clients` and `book` are the
    /// live ones by default; a witness hands in its own.
    static func hiresCover(forItemId itemId: String, using clients: CatalogClients = .live,
                           book: (String) -> LibriVoxBook? = {
                               FreeCatalogProvider.shared.librivoxBook(forId: $0)
                           }) async -> URL? {
        if let cached = resolved[itemId] { return cached }
        guard itemId.hasPrefix(FreeCatalog.librivoxPrefix),
              let rss = book(itemId)?.url_rss, let url = URL(string: rss) else {
            return nil
        }
        do {
            let data = try await clients.librivox.rssFeed(url)
            // The book's own image by the podcast rule: the channel's, never
            // an episode's (the hi-res cover is a real archive.org scan).
            let found = String(data: data, encoding: .utf8).flatMap { FeedArtworkLookup.channelImageURL(fromHead: $0) }
            resolved[itemId] = found
            return found
        } catch {
            // Not remembered: offline or a cancelled load is no answer about
            // the image, and the next ask may find it.
            Logger.library.notice("FREECAT hires-cover failed (thumb stays): \(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }

    /// The cover that goes with an upload: the hi-res one, else the thumb
    /// the app shows.
    static func uploadCover(forItemId itemId: String, using clients: CatalogClients = .live,
                            book: (String) -> LibriVoxBook? = {
                                FreeCatalogProvider.shared.librivoxBook(forId: $0)
                            },
                            thumb: (String) -> URL? = {
                                FreeCatalogProvider.shared.coverURL(forItemId: $0)
                            }) async -> URL? {
        if let hires = await hiresCover(forItemId: itemId, using: clients, book: book) { return hires }
        return thumb(itemId)
    }
}
