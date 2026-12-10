// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

// Jellyfin wire DTOs (Etappe 2). Internal to the Jellyfin client/provider
// boundary, exactly like the `Subsonic*` Decodables. Jellyfin JSON is
// PascalCase; CodingKeys map to Swift names. Only the fields the provider
// maps into the domain types.

nonisolated struct JFAuthResponse: Decodable {
    let accessToken: Secret?
    let user: JFUser?
    enum CodingKeys: String, CodingKey {
        case accessToken = "AccessToken"
        case user = "User"
    }

    /// The token is read as a string into a secret: an entry, not a door.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decodeIfPresent(String.self, forKey: .accessToken).map(Secret.init)
        user = try container.decodeIfPresent(JFUser.self, forKey: .user)
    }
}

nonisolated struct JFUser: Decodable {
    let id: String
    let name: String?
    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
    }
}

/// The state of a Quick Connect code (`/QuickConnect/Initiate`, `/Connect`).
nonisolated struct JFQuickConnectState: Decodable {
    let secret: Secret?
    let code: String?
    let authenticated: Bool?
    enum CodingKeys: String, CodingKey {
        case secret = "Secret"
        case code = "Code"
        case authenticated = "Authenticated"
    }

    /// The secret is read as a string into a secret: an entry, not a door.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        secret = try container.decodeIfPresent(String.self, forKey: .secret).map(Secret.init)
        code = try container.decodeIfPresent(String.self, forKey: .code)
        authenticated = try container.decodeIfPresent(Bool.self, forKey: .authenticated)
    }
}

nonisolated struct JFItemsResult: Decodable {
    /// The items that carry an id; one without leaves the list
    /// (`Identified`), it used to fail the whole answer.
    let items: [JFItem]?
    /// How many items left `items` for want of an id: a page that lost one
    /// is no last page, and a listing that lost one is not whole.
    let itemsDropped: Int
    /// How many items the whole listing holds, beyond this page.
    var totalRecordCount: Int? = nil
    enum CodingKeys: String, CodingKey {
        case items = "Items"
        case totalRecordCount = "TotalRecordCount"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let list = try c.identified(JFItem.self, forKey: .items)
        items = list.items
        itemsDropped = list.dropped
        totalRecordCount = try c.decodeIfPresent(Int.self, forKey: .totalRecordCount)
    }
}

nonisolated struct JFItem: IdentifiedEntry {
    static var idKey: String { "Id" }
    let id: String
    let name: String?
    let type: String?             // "MusicAlbum" | "Audio" | "MusicArtist" | "Playlist" | "AudioBook"
    /// The library's kind, on a `/Views` entry. "books" is what the
    /// audiobook path looks for.
    let collectionType: String?
    /// 100-ns ticks (Jellyfin's duration unit). Divide by 10_000_000 for seconds.
    let runTimeTicks: Double?
    let indexNumber: Int?
    let productionYear: Int?
    let genres: [String]?
    let album: String?
    let albumId: String?
    let albumArtist: String?
    let artists: [String]?
    let overview: String?
    let dateCreated: String?      // ISO-8601
    let childCount: Int?
    let userData: JFUserData?
    /// Entry id WITHIN a playlist (removal is addressed by this, not the song id).
    let playlistItemId: String?
    /// The folder an item sits in. The audiobook fold groups the
    /// `AudioBook` files of one folder into one book by this.
    let parentId: String?
    enum CodingKeys: String, CodingKey {
        case id = "Id", name = "Name", type = "Type"
        case collectionType = "CollectionType"
        case runTimeTicks = "RunTimeTicks", indexNumber = "IndexNumber"
        case productionYear = "ProductionYear", genres = "Genres"
        case album = "Album", albumId = "AlbumId", albumArtist = "AlbumArtist"
        case artists = "Artists", overview = "Overview"
        case dateCreated = "DateCreated", childCount = "ChildCount"
        case userData = "UserData"
        case playlistItemId = "PlaylistItemId"
        case parentId = "ParentId"
    }
}

nonisolated struct JFUserData: Decodable {
    let isFavorite: Bool?
    let playCount: Int?
    /// The listening position, in 100-ns ticks. MEASURED as the one
    /// road that carries: the session route (`/Sessions/Playing…`) read back
    /// as 0, this one read back identical.
    let playbackPositionTicks: Double?
    let played: Bool?
    /// When the server last saw this item played, ISO-8601. The only date a
    /// listing carries about a position, so it is what a book row sorts by.
    let lastPlayedDate: String?
    enum CodingKeys: String, CodingKey {
        case isFavorite = "IsFavorite"
        case playCount = "PlayCount"
        case playbackPositionTicks = "PlaybackPositionTicks"
        case played = "Played"
        case lastPlayedDate = "LastPlayedDate"
    }
}

nonisolated struct JFCreatedPlaylist: Decodable {
    let id: String?
    enum CodingKeys: String, CodingKey { case id = "Id" }
}

nonisolated struct JFLyricsResponse: Decodable {
    let metadata: JFLyricsMetadata?
    let lyrics: [JFLyricLine]?
    enum CodingKeys: String, CodingKey {
        case metadata = "Metadata"
        case lyrics = "Lyrics"
    }
}

nonisolated struct JFLyricsMetadata: Decodable {
    let isSynced: Bool?
    enum CodingKeys: String, CodingKey { case isSynced = "IsSynced" }
}

nonisolated struct JFLyricLine: Decodable {
    /// Start in 100-ns ticks (synced lyrics only).
    let start: Double?
    let text: String?
    enum CodingKeys: String, CodingKey { case start = "Start", text = "Text" }
}
