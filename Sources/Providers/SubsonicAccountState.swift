// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What one run learned at one account of a Subsonic server. Another
/// account gets a state of its own instead of this one emptied: a question
/// still on its way holds the state it began with, writes its answer there,
/// and nobody reads it any more.
@MainActor
final class SubsonicAccountState {
    /// The account it belongs to (`ScrobbleBook.account`); nil until the
    /// settings were read once.
    var account: String?

    init(account: String?) { self.account = account }

    /// What the pages show, read anew after a reload of the settings.
    struct Lists {
        /// Songs (id and start offset) per item id, so a write can tell
        /// which song is playing. Keyed by item id, because the detail of an
        /// album on a page must not replace the songs of the one playing.
        var songs: [String: [ScrobbleTurn.Song]] = [:]
        /// Per-track play counts of the last detail fetch, by item id.
        var playCounts: [String: [Int?]] = [:]
        /// Albums the user starred, nil while unread.
        var starredAlbums: Set<String>?
        /// The covers and the artists of a playlist, by its raw id.
        var pictures: [String: [String]] = [:]
        var artistNames: [String: [String]] = [:]

        /// The songs of a playlist changed: its card asks for the covers and
        /// the artists again.
        mutating func forgetCard(of rawId: String) {
            pictures[rawId] = nil
            artistNames[rawId] = nil
        }
    }
    var lists = Lists()

    /// Id to the album or song last seen, so `AppSession.libraryItem(forId:)`
    /// can resolve a queued title for Up Next and the automatic continue.
    var itemsById: [String: LibraryItem] = [:]
    /// Artists surfaced by search, kept for the artist route (domain type).
    var searchedArtistsById: [String: MusicArtist] = [:]
    /// The song each item counted last, and the songs of what plays.
    let scrobbles = ScrobbleBook.overDownloads()
    /// Where titles were heard whose songs the server still has to name, in
    /// the order it was heard. An entry stands as long as its one question.
    var heard: [String: [(currentTime: Double, duration: Double)]] = [:]
    /// Items someone here asked for in this run. A stand of another one is
    /// a write sent later out of the queue: its song was counted when it
    /// played.
    var asked: Set<String> = []
    /// The song a bookmark was last written for, per item, so the bookmark
    /// of the song before is removed on a song change.
    var lastBookmarkedSong: [String: String] = [:]
    /// A song of what plays the server no longer knows, and the songs the
    /// title holds now. The player goes on with the list it loaded.
    var songsInstead: [String: (refused: String, songs: [ScrobbleTurn.Song])] = [:]
    /// Items whose bookmarks did not read when they were opened: no
    /// bookmark is written for them until a read succeeds, so a stand of
    /// another device this one never saw is not overwritten by an older one.
    var bookmarksUnread: Set<String> = []
    /// What the server said about its bookmarks, kept by the one read.
    var bookmarks = BookmarkAnswer()
    /// Whether the last `fetchAllProgress` had the server's word on the
    /// bookmarks: they read, or it has none. The queue compares with that
    /// answer, so a read of one page beside it does not count.
    var standsAnswered = false
    /// The items with a bookmark whose songs the last `fetchAllProgress`
    /// did not get: their place is not known.
    var standsUnread: Set<String> = []
    /// The playlists of the last answer: their stands lie on this device,
    /// so a list that does not read now still names whose they are.
    var playlistsSeen: [MusicPlaylist] = []
}
