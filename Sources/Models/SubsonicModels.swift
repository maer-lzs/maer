// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// Subsonic API responses are wrapped in a `"subsonic-response"` object; every
/// endpoint returns a subset of the fields here (all optional). We decode one
/// flexible body instead of a generic per-endpoint envelope.
nonisolated struct SubsonicEnvelope: Decodable {
    let subsonicResponse: SubsonicBody
    enum CodingKeys: String, CodingKey { case subsonicResponse = "subsonic-response" }
}

nonisolated struct SubsonicBody: Decodable {
    let status: String?
    let version: String?
    /// The server's own name for itself (OpenSubsonic), e.g. "navidrome".
    let type: String?
    /// The server's own version (OpenSubsonic), e.g. "0.64.2 (38dc2727)".
    let serverVersion: String?
    let error: SubsonicAPIError?
    let albumList2: SubsonicAlbumList?
    let album: SubsonicAlbum?           // getAlbum (album with songs)
    let artists: SubsonicArtistsIndex?  // getArtists
    let artist: SubsonicArtist?         // getArtist (artist with albums)
    let searchResult3: SubsonicSearchResult3?
    let playlists: SubsonicPlaylists?
    let playlist: SubsonicPlaylist?     // getPlaylist (playlist with entries)
    let starred2: SubsonicStarred2?     // getStarred2
    let artistInfo2: SubsonicArtistInfo?    // getArtistInfo2
    let albumInfo: SubsonicAlbumInfo?       // getAlbumInfo2
    let topSongs: SubsonicTopSongs?         // getTopSongs
    let lyricsList: SubsonicLyricsList?     // getLyricsBySongId (OpenSubsonic)
    let song: SubsonicSong?                 // getSong
    let randomSongs: SubsonicRandomSongs?   // getRandomSongs (whole-library shuffle)
    let bookmarks: SubsonicBookmarks?       // getBookmarks (playlist continue-listening)
    let genres: SubsonicGenres?             // getGenres
    let songsByGenre: SubsonicSongsByGenre? // getSongsByGenre
    let musicFolders: SubsonicMusicFolders? // getMusicFolders
    let openSubsonicExtensions: [SubsonicSignIn.Extension]? // getOpenSubsonicExtensions
    let scanStatus: SubsonicScanStatus?     // getScanStatus
}

/// getScanStatus. `count` is the number of songs the server holds and
/// `lastScan` (Navidrome) when it last looked at its folders; together they
/// say whether anything can have changed since the song list was taken.
nonisolated struct SubsonicScanStatus: Decodable {
    let count: Int?
    let lastScan: String?
}

/// getMusicFolders. The top-level folders a server is configured with. This
/// is the ONE level a Subsonic server separates its stock on, so it is the
/// level on which "this half is music, that half is audiobooks" can be
/// answered without guessing. The id arrives as a number in the JSON but
/// travels as a string everywhere else (query param, stored assignment).
nonisolated struct SubsonicMusicFolders: Decodable {
    let musicFolder: [SubsonicMusicFolder]?
}
nonisolated struct SubsonicMusicFolder: Decodable {
    let id: SubsonicFolderID?
    let name: String?
}

/// Servers disagree on whether the folder id is a number or a string; both
/// forms appear in the wild, and a decoding failure here would present as
/// "your server has no folders".
nonisolated struct SubsonicFolderID: Decodable {
    let value: String

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let int = try? container.decode(Int.self) { value = String(int) }
        else { value = try container.decode(String.self) }
    }
}

// GetGenres. The genre NAME arrives as the element content, which the
// Subsonic JSON serialization ships under the "value" key.
nonisolated struct SubsonicGenres: Decodable {
    let genre: [SubsonicGenre]?
}
nonisolated struct SubsonicGenre: Decodable {
    let value: String?
    let songCount: Int?
    let albumCount: Int?
}
nonisolated struct SubsonicSongsByGenre: Decodable {
    let song: [SubsonicSong]?
    /// How many songs left the page for want of an id (`SubsonicPage`).
    let songDropped: Int

    private enum CodingKeys: String, CodingKey { case song }
    init(from decoder: Decoder) throws {
        let page = try decoder.container(keyedBy: CodingKeys.self).identified(SubsonicSong.self, forKey: .song)
        song = page.items
        songDropped = page.dropped
    }
}

// MARK: - OpenSubsonic metadata. Empty fields are NORMAL. A server
// without configured agents returns nothing; UI sections appear only with
// content, never as errors.

nonisolated struct SubsonicArtistInfo: Decodable {
    let biography: String?
    let musicBrainzId: String?
    let smallImageUrl: String?
    let mediumImageUrl: String?
    let largeImageUrl: String?
    let similarArtist: [SubsonicArtist]?
}

nonisolated struct SubsonicAlbumInfo: Decodable {
    let notes: String?
    let musicBrainzId: String?
    let smallImageUrl: String?
    let mediumImageUrl: String?
    let largeImageUrl: String?
}

nonisolated struct SubsonicTopSongs: Decodable {
    let song: [SubsonicSong]?
}

nonisolated struct SubsonicRandomSongs: Decodable {
    let song: [SubsonicSong]?
}

nonisolated struct SubsonicBookmarks: Decodable {
    let bookmark: [SubsonicBookmark]?
}

/// A Subsonic play-position bookmark: a song (`entry`) + a position in ms + an
/// optional `comment` (Mär stores the enclosing playlist item id there. A song
/// can be in several playlists, but a bookmark only knows song+position).
nonisolated struct SubsonicBookmark: Decodable {
    let position: Int?          // milliseconds into the song
    let comment: String?
    let created: String?        // ISO-8601
    let changed: String?        // ISO-8601 (most-recent wins)
    let entry: SubsonicSong?
}

/// OpenSubsonic structured lyrics: optionally time-synced lines.
nonisolated struct SubsonicLyricsList: Decodable {
    let structuredLyrics: [SubsonicStructuredLyrics]?
}

nonisolated struct SubsonicStructuredLyrics: Decodable {
    let lang: String?
    let synced: Bool?
    let offset: Double?          // global offset in ms
    let line: [SubsonicLyricsLine]?
}

nonisolated struct SubsonicLyricsLine: Decodable {
    let start: Double?           // ms from song start (synced only)
    let value: String

    enum CodingKeys: String, CodingKey { case start, value }
}

/// In an extension, so the memberwise init stays.
nonisolated extension SubsonicLyricsLine {
    /// A line whose text arrives as a number reads as that number's text;
    /// before, one such line failed the whole answer.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(start: c.lenientDouble(.start), value: c.lenientText(.value) ?? "")
    }
}

/// Fields read whatever their JSON type, so one entry of a server's odd
/// typing does not fail the whole envelope (`SubsonicError.decoding`).
nonisolated extension KeyedDecodingContainer {
    /// A text, or a number's text; nil when it is neither.
    func lenientText(_ key: Key) -> String? {
        // bearable, because a field of another type is asked in the next form
        if let text = try? decode(String.self, forKey: key) { return text }
        // bearable, because a field of another type is asked in the next form
        if let whole = try? decode(Int.self, forKey: key) { return String(whole) }
        // bearable, because a field of no form reads as none
        if let number = try? decode(Double.self, forKey: key), number.isFinite { return String(number) }
        return nil
    }

    /// A whole number, or a text that is one; nil when it is neither.
    func lenientInt(_ key: Key) -> Int? {
        // bearable, because a field of another type is asked in the next form
        if let whole = try? decode(Int.self, forKey: key) { return whole }
        // bearable, because a field of no form reads as none
        if let text = try? decode(String.self, forKey: key) { return WholeNumber.of(text: text) }
        return nil
    }

    /// A finite number, or a text that is one; nil when it is neither.
    func lenientDouble(_ key: Key) -> Double? {
        // bearable, because a field of another type is asked in the next form
        if let number = try? decode(Double.self, forKey: key) { return number.isFinite ? number : nil }
        // bearable, because a field of no form reads as none
        if let text = try? decode(String.self, forKey: key), let number = Double(text), number.isFinite { return number }
        return nil
    }
}

/// One whole number in a list, from a number or a text; nil when neither,
/// so the list keeps its other entries.
nonisolated struct LenientInt: Decodable {
    let value: Int?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        // bearable, because an entry of another type is asked in the next form
        if let whole = try? c.decode(Int.self) { value = whole; return }
        // bearable, because an entry of no form reads as none
        value = (try? c.decode(String.self)).flatMap { WholeNumber.of(text: $0) }
    }
}

/// Starred (favorited) content. Used for the album favorite state.
nonisolated struct SubsonicStarred2: Decodable {
    let album: [SubsonicAlbum]?
    let song: [SubsonicSong]?
    let artist: [SubsonicArtist]?
}

nonisolated struct SubsonicAPIError: Decodable {
    let code: Int
    let message: String?

    enum CodingKeys: String, CodingKey { case code, message }
}

nonisolated extension SubsonicAPIError {
    /// A code as text reads as its number, one of no form as 0 (the
    /// protocol's "a generic error"); before, it failed the whole answer
    /// and the server's message was lost.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(code: c.lenientInt(.code) ?? 0, message: c.lenientText(.message))
    }
}

nonisolated struct SubsonicAlbumList: Decodable {
    let album: [SubsonicAlbum]?
    /// How many albums left the page for want of an id (`SubsonicPage`).
    let albumDropped: Int

    private enum CodingKeys: String, CodingKey { case album }
    init(from decoder: Decoder) throws {
        let page = try decoder.container(keyedBy: CodingKeys.self).identified(SubsonicAlbum.self, forKey: .album)
        album = page.items
        albumDropped = page.dropped
    }
}

/// Funkwhale compat: ids arrive as NUMBER there, as string on
/// Navidrome & co. ONE shared decode accepts both and yields a
/// String. The known ecosystem quirk, not Funkwhale-exclusive.
extension KeyedDecodingContainer {
    nonisolated func lenientID(forKey key: Key) throws -> String {
        if let s = try? decode(String.self, forKey: key) { return s }
        if let i = try? decode(Int.self, forKey: key) { return String(i) }
        throw DecodingError.typeMismatch(String.self, .init(
            codingPath: codingPath + [key],
            debugDescription: "id is neither string nor int"))
    }

    /// The optional form of the same rule, for every id-like field that
    /// may be absent. Measured on Funkwhale 1.2.10: `artistId` arrives as
    /// a number, and a strict String decode threw away the whole album.
    nonisolated func lenientIDIfPresent(forKey key: Key) throws -> String? {
        guard contains(key), try !decodeNil(forKey: key) else { return nil }
        return try lenientID(forKey: key)
    }

    /// A list of entries that carry an id, with how many left it; absent or
    /// null as no list.
    nonisolated func identified<Element: IdentifiedEntry>(_ type: Element.Type,
                                                         forKey key: Key) throws -> Identified<Element> {
        try decodeIfPresent(Identified<Element>.self, forKey: key) ?? Identified(items: nil)
    }

    /// Every list of entries that carry an id, also in a synthesized
    /// conformance: the entries without one leave it (`Identified`).
    nonisolated func decodeIfPresent<Element: SubsonicIdentified>(_ type: [Element].Type,
                                                                  forKey key: Key) throws -> [Element]? {
        try identified(Element.self, forKey: key).items
    }
}

/// A Subsonic entry that carries an id; its lists leave out the entries
/// without one (`Identified`). Songs, albums, artists, playlists.
nonisolated protocol SubsonicIdentified: IdentifiedEntry {}

/// An entry of a server's list that carries an id under `idKey` (`id` for
/// Subsonic, `Id` for Jellyfin); its lists go through `Identified`.
nonisolated protocol IdentifiedEntry: Decodable {
    static var idKey: String { get }
}

nonisolated extension IdentifiedEntry {
    static var idKey: String { "id" }
}

/// A list of entries of a server that carry an id. An entry without a
/// readable id leaves the list, and the rest stands: one such entry used to
/// fail the whole answer, an album with all its songs. An entry WITH an id
/// that does not decode still fails, as before. `dropped` counts the
/// entries that left: a list that lost one is not the whole list, and
/// nothing that removes by it may take it so.
nonisolated struct Identified<Element: IdentifiedEntry>: Decodable {
    let items: [Element]?
    /// How many entries left the list for want of an id.
    let dropped: Int

    init(items: [Element]?) {
        self.items = items
        dropped = 0
    }

    init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer()
        var kept: [Element] = []
        var dropped = 0
        while !list.isAtEnd {
            if let entry = try list.decode(Candidate.self).entry { kept.append(entry) } else { dropped += 1 }
        }
        items = kept
        self.dropped = dropped
        if dropped > 0 {
            Logger.music.notice("SUBSONIC unidentified dropped kind=\(String(describing: Element.self), privacy: .public) count=\(dropped)")
        }
    }

    /// One entry: nil when it carries no readable id, else the entry as it
    /// decodes, with every failure it has.
    private struct Candidate: Decodable {
        let entry: Element?
        private struct Key: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }
        init(from decoder: Decoder) throws {
            let keyed = try decoder.container(keyedBy: Key.self)
            guard (try? keyed.lenientIDIfPresent(forKey: Key(stringValue: Element.idKey))) ?? nil != nil else {
                entry = nil
                return
            }
            entry = try Element(from: decoder)
        }
    }
}

extension Identified: Sendable where Element: Sendable {}
extension Identified: Equatable where Element: Equatable {}

/// One page of a list: the entries that stayed, and how many came. A page
/// ends a listing only when fewer CAME than were asked for.
nonisolated struct SubsonicPage<Element: Decodable> {
    let items: [Element]
    let received: Int

    init(items: [Element]?, dropped: Int) {
        self.items = items ?? []
        received = self.items.count + dropped
    }

    var dropped: Int { received - items.count }
}

extension SubsonicPage: Sendable where Element: Sendable {}

/// An album. `getAlbumList2` returns it without `song`; `getAlbum` includes the
/// track list in `song`.
nonisolated struct SubsonicAlbum: SubsonicIdentified, Identifiable {
    let id: String
    let name: String?
    let artist: String?
    let artistId: String?
    let coverArt: String?
    let songCount: Int?
    let duration: Int?
    let year: Int?
    let genre: String?
    let created: String?
    /// OpenSubsonic: release MBID. Key into the Cover Art Archive.
    let musicBrainzId: String?
    /// OpenSubsonic: when the album was last played, ISO-8601; a server
    /// without OpenSubsonic sends nothing.
    var played: String? = nil
    let song: [SubsonicSong]?

    enum CodingKeys: String, CodingKey {
        case id, name, artist, artistId, coverArt, songCount, duration, year,
             genre, created, musicBrainzId, played, song
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.lenientID(forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        artist = try c.decodeIfPresent(String.self, forKey: .artist)
        artistId = try c.lenientIDIfPresent(forKey: .artistId)
        coverArt = try c.decodeIfPresent(String.self, forKey: .coverArt)
        songCount = try c.decodeIfPresent(Int.self, forKey: .songCount)
        duration = try c.decodeIfPresent(Int.self, forKey: .duration)
        year = try c.decodeIfPresent(Int.self, forKey: .year)
        genre = try c.decodeIfPresent(String.self, forKey: .genre)
        created = try c.decodeIfPresent(String.self, forKey: .created)
        musicBrainzId = try c.decodeIfPresent(String.self, forKey: .musicBrainzId)
        played = try c.decodeIfPresent(String.self, forKey: .played)
        song = try c.identified(SubsonicSong.self, forKey: .song).items
    }
    init(id: String, name: String?, artist: String?, artistId: String?,
         coverArt: String?, songCount: Int?, duration: Int?, year: Int?,
         genre: String?, created: String?, musicBrainzId: String?, song: [SubsonicSong]?) {
        self.id = id; self.name = name; self.artist = artist; self.artistId = artistId
        self.coverArt = coverArt; self.songCount = songCount; self.duration = duration
        self.year = year; self.genre = genre; self.created = created
        self.musicBrainzId = musicBrainzId; self.song = song
    }
}

nonisolated struct SubsonicSong: SubsonicIdentified, Identifiable {
    let id: String
    let title: String?
    let album: String?
    /// Album key for mosaic dedupe (Korrektur 01.08): per-SONG coverArt ids
    /// (Navidrome `mf-…`) defeat cover-id dedupe. The album is the identity.
    let albumId: String?
    let artist: String?
    let track: Int?
    let discNumber: Int?
    let duration: Int?
    let coverArt: String?
    let size: Int64?
    let suffix: String?
    let contentType: String?
    /// Play count (OpenSubsonic/Navidrome). Basis for the client-side
    /// "Top Songs" ranking on album/playlist pages. nil on plain servers.
    let playCount: Int?
    /// When the server added the song, and when this user last played it
    /// (ISO 8601, both OpenSubsonic/Navidrome). The song list sorts by them.
    let created: String?
    let played: String?

    enum CodingKeys: String, CodingKey {
        case id, title, album, albumId, artist, track, discNumber, duration, coverArt,
             size, suffix, contentType, playCount, created, played
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.lenientID(forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        album = try c.decodeIfPresent(String.self, forKey: .album)
        // bearable, because an album id that does not read is no album id, and the song stands without its album.
        albumId = c.contains(.albumId) ? try? c.lenientID(forKey: .albumId) : nil
        artist = try c.decodeIfPresent(String.self, forKey: .artist)
        track = try c.decodeIfPresent(Int.self, forKey: .track)
        discNumber = try c.decodeIfPresent(Int.self, forKey: .discNumber)
        duration = try c.decodeIfPresent(Int.self, forKey: .duration)
        coverArt = try c.decodeIfPresent(String.self, forKey: .coverArt)
        size = try c.decodeIfPresent(Int64.self, forKey: .size)
        suffix = try c.decodeIfPresent(String.self, forKey: .suffix)
        contentType = try c.decodeIfPresent(String.self, forKey: .contentType)
        playCount = try c.decodeIfPresent(Int.self, forKey: .playCount)
        created = try c.decodeIfPresent(String.self, forKey: .created)
        played = try c.decodeIfPresent(String.self, forKey: .played)
    }
}

nonisolated struct SubsonicArtistsIndex: Decodable {
    let index: [SubsonicArtistIndexEntry]?
}

nonisolated struct SubsonicArtistIndexEntry: Decodable {
    let name: String?
    let artist: [SubsonicArtist]?
}

nonisolated struct SubsonicArtist: SubsonicIdentified, Identifiable {
    let id: String
    let name: String?
    let coverArt: String?
    let albumCount: Int?
    let album: [SubsonicAlbum]?   // getArtist

    enum CodingKeys: String, CodingKey { case id, name, coverArt, albumCount, album }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.lenientID(forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        coverArt = try c.decodeIfPresent(String.self, forKey: .coverArt)
        albumCount = try c.decodeIfPresent(Int.self, forKey: .albumCount)
        album = try c.identified(SubsonicAlbum.self, forKey: .album).items
    }
    init(id: String, name: String?, coverArt: String?, albumCount: Int?, album: [SubsonicAlbum]?) {
        self.id = id; self.name = name; self.coverArt = coverArt
        self.albumCount = albumCount; self.album = album
    }
}

nonisolated struct SubsonicSearchResult3: Decodable {
    let artist: [SubsonicArtist]?
    let album: [SubsonicAlbum]?
    let song: [SubsonicSong]?
    /// How many songs left the page for want of an id (`SubsonicPage`).
    let songDropped: Int

    private enum CodingKeys: String, CodingKey { case artist, album, song }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        artist = try c.identified(SubsonicArtist.self, forKey: .artist).items
        album = try c.identified(SubsonicAlbum.self, forKey: .album).items
        let songs = try c.identified(SubsonicSong.self, forKey: .song)
        song = songs.items
        songDropped = songs.dropped
    }

    init(artist: [SubsonicArtist]?, album: [SubsonicAlbum]?, song: [SubsonicSong]?) {
        self.artist = artist; self.album = album; self.song = song
        songDropped = 0
    }
}

nonisolated struct SubsonicPlaylists: Decodable {
    let playlist: [SubsonicPlaylist]?
}

nonisolated struct SubsonicPlaylist: SubsonicIdentified, Identifiable {
    let id: String
    let name: String?
    let songCount: Int?
    let duration: Int?
    let coverArt: String?
    let owner: String?
    /// ISO-8601 last-modified timestamp. The playlist cards sort "recently changed first".
    let changed: String?
    let entry: [SubsonicSong]?   // getPlaylist
    /// How many entries left `entry` for want of an id: a list that lost
    /// one may not be removed from by position (`PlaylistRemoval.mayRemove`).
    let entryDropped: Int

    enum CodingKeys: String, CodingKey {
        case id, name, songCount, duration, coverArt, owner, changed, entry
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.lenientID(forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        songCount = try c.decodeIfPresent(Int.self, forKey: .songCount)
        duration = try c.decodeIfPresent(Int.self, forKey: .duration)
        coverArt = try c.decodeIfPresent(String.self, forKey: .coverArt)
        owner = try c.decodeIfPresent(String.self, forKey: .owner)
        changed = try c.decodeIfPresent(String.self, forKey: .changed)
        let entries = try c.identified(SubsonicSong.self, forKey: .entry)
        entry = entries.items
        entryDropped = entries.dropped
    }
    init(id: String, name: String?, songCount: Int?, duration: Int?,
         coverArt: String?, owner: String?, changed: String?, entry: [SubsonicSong]?) {
        self.id = id; self.name = name; self.songCount = songCount; self.duration = duration
        self.coverArt = coverArt; self.owner = owner; self.changed = changed; self.entry = entry
        entryDropped = 0
    }
}
