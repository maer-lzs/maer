// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Ids either carry a NAMESPACE (`sub:`, `gut:`, …) or
/// they are library ids. Everything with a namespace belongs to the source that
/// owns it. And an UNKNOWN namespace belongs to nobody, so it must never be
/// sent to the library server.
///
/// This turns the router's rule around: it used to list what goes elsewhere and
/// send the rest to Audiobookshelf. One forgotten entry therefore produced
/// server requests for ids that cannot exist there. Now the fallback is only
/// reached by ids that carry no namespace at all.
nonisolated enum ItemNamespace {
    /// Every namespace the app knows. Library ids (no namespace) are NOT here.
    static let known: Set<String> = {
        var all: Set<String> = ["local:", "abspod:", "rss:", "sub:", "jf:", "radio:", routinePrefix, folderShowPrefix]
        for prefix in FreeCatalog.allPrefixes { all.insert(prefix) }
        return all
    }()

    /// The namespace of an id, or nil when it carries none (= a library id).
    /// Only a LEADING, non-empty scheme counts. A colon inside a path (as
    /// local file ids can have) is not a namespace.
    static func of(_ itemId: String) -> String? {
        guard let colon = itemId.firstIndex(of: ":") else { return nil }
        let scheme = itemId[itemId.startIndex..<colon]
        guard !scheme.isEmpty, scheme.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return String(itemId[itemId.startIndex...colon])
    }

    /// True when the id belongs to a source the app knows.
    static func isKnown(_ itemId: String) -> Bool {
        guard let ns = of(itemId) else { return true }   // library id
        return known.contains(ns)
    }

    /// The guard that would have prevented the lockout: an id from an unknown
    /// namespace must not produce a request to the library server.
    static func mayReachLibraryServer(_ itemId: String) -> Bool {
        of(itemId) == nil
    }

    // MARK: - The source questions, asked here and nowhere else

    /// Views and view models ask THESE, never `hasPrefix("<source>:")`
    /// themselves (a fence keeps it so): the spelling of a namespace is
    /// one fact, and it lives in one file. A provider may still check its
    /// own namespace; that is what a provider is.
    static func isRSS(_ itemId: String) -> Bool { itemId.hasPrefix("rss:") }
    static func isABSPodcast(_ itemId: String) -> Bool { itemId.hasPrefix("abspod:") }
    /// All podcasts of an Audiobookshelf server as one, where none is named.
    static let absPodcasts = "abspod:"
    /// A podcast episode of either home, RSS or the Audiobookshelf server.
    static func isPodcastEpisode(_ itemId: String) -> Bool { isRSS(itemId) || isABSPodcast(itemId) }
    /// A title of the Audiobookshelf server: a library id or one of its
    /// podcast episodes. Signing out of the server forgets what shows it.
    static func isAudiobookshelf(_ itemId: String) -> Bool { of(itemId) == nil || isABSPodcast(itemId) }
    static func isSubsonic(_ itemId: String) -> Bool { itemId.hasPrefix("sub:") }
    /// The id a kept Subsonic cover carries in the server stamps: its file
    /// name is its server's cover id, which two servers can share.
    static func subsonicCoverStampId(fileKey: String) -> String { "sub:cover:" + fileKey }
    /// A title of the Jellyfin server; an address switch forgets what shows it.
    static func isJellyfin(_ itemId: String) -> Bool { itemId.hasPrefix("jf:") }

    /// The server that owns a title, by its family: the library of the
    /// Audiobookshelf server for an id without a namespace, Jellyfin,
    /// Subsonic; nil for a title without a server of its own (feeds,
    /// catalogues, stations, local files, the server's podcast episodes).
    enum ServerFamily: Equatable, Sendable { case library, jellyfin, subsonic }

    static func serverFamily(of itemId: String) -> ServerFamily? {
        if of(itemId) == nil { return .library }
        if isJellyfin(itemId) { return .jellyfin }
        if isSubsonic(itemId) { return .subsonic }
        return nil
    }
    /// The server's own id behind a Jellyfin id of one kind
    /// (`jf:<kind>:<id>`), nil for another kind or namespace. Pure, so a
    /// rule in Models reads it without the provider.
    static func jellyfinId(_ itemId: String, kind: String) -> String? {
        let prefix = "jf:\(kind):"
        guard itemId.hasPrefix(prefix) else { return nil }
        return String(itemId.dropFirst(prefix.count))
    }
    static func isRadio(_ itemId: String) -> Bool { itemId.hasPrefix("radio:") }
    /// The two id forms inside the radio namespace, spelled here with the
    /// namespaces: a community station carries its radio-browser UUID, a
    /// station entered by hand a UUID of its own. The radio model builds
    /// and reads its ids through these.
    static let radioBrowserPrefix = "radio:rb:"
    static let radioManualPrefix = "radio:manual:"
    /// A routine's rule over a show (`RoutineRule`), not a title. A start
    /// turns it into episodes and a list page shows its line
    /// (`RoutinePlayback`); it never reaches a source.
    static let routinePrefix = "rule:"
    static func isRoutineRule(_ itemId: String) -> Bool { itemId.hasPrefix(routinePrefix) }
    /// A show as the entry of a podcast folder (`PodcastFolder`), not a
    /// title: a start turns it into its newest unheard episode.
    static let folderShowPrefix = "show:"
    /// An entry that stands for a show and reaches no source: a routine's
    /// rule or a show in a folder. Its cover and snapshot are its show's.
    static func standsForShow(_ itemId: String) -> Bool {
        isRoutineRule(itemId) || itemId.hasPrefix(folderShowPrefix)
    }
    /// One chapter of a book as an entry of Up Next
    /// (`chapter:<start in ms>:<book id>`), not a title of its own: every
    /// question about its source, cover or download is the book's. The start
    /// names the chapter, not its place in the list, so a chapter inserted
    /// before it on the server does not move the entry. The namespace is not
    /// a library id, so the entry itself never reaches the library server.
    static let chapterPrefix = "chapter:"
    /// A chapter entry of a book heard chapter by chapter
    /// (`chapters:<start in ms>:<book id>`): at its end the next chapter of
    /// the book joins the end of Up Next.
    static let chaptersPrefix = "chapters:"

    static func chapterEntryId(bookId: String, startMs: Int, continues: Bool = false) -> String {
        "\(continues ? chaptersPrefix : chapterPrefix)\(startMs):\(bookId)"
    }

    /// The book and the start of a chapter entry, and whether it continues
    /// chapter by chapter; nil for any other id.
    static func chapterEntry(_ itemId: String) -> (bookId: String, startMs: Int, continues: Bool)? {
        let continues = itemId.hasPrefix(chaptersPrefix)
        guard continues || itemId.hasPrefix(chapterPrefix) else { return nil }
        let rest = itemId.dropFirst(continues ? chaptersPrefix.count : chapterPrefix.count)
        guard let colon = rest.firstIndex(of: ":"),
              let startMs = Int(rest[rest.startIndex..<colon]), startMs >= 0
        else { return nil }
        let bookId = String(rest[rest.index(after: colon)...])
        guard !bookId.isEmpty, !bookId.hasPrefix(chapterPrefix), !bookId.hasPrefix(chaptersPrefix) else { return nil }
        return (bookId, startMs, continues)
    }

    /// The id every source question goes to: the book of a chapter entry,
    /// any other id as it is.
    static func bookOrSelf(_ itemId: String) -> String {
        chapterEntry(itemId)?.bookId ?? itemId
    }
    static func isLocal(_ itemId: String) -> Bool { itemId.hasPrefix("local:") }
    static func isCatalog(_ itemId: String) -> Bool { FreeCatalog.allPrefixes.contains(where: itemId.hasPrefix) }

    /// The source an id belongs to by its namespace, in the order the
    /// session asks; nil for every other id (the library server's own and an
    /// unknown namespace, which the session tells apart itself). The one
    /// rule the session routes a provider and an item by.
    enum Source: Equatable, Sendable {
        case local, absPodcast, rss, subsonic, jellyfin, radio, catalog
    }

    static func source(of itemId: String) -> Source? {
        if isLocal(itemId) { return .local }
        if isABSPodcast(itemId) { return .absPodcast }
        if isRSS(itemId) { return .rss }
        if isSubsonic(itemId) { return .subsonic }
        if isJellyfin(itemId) { return .jellyfin }
        if isRadio(itemId) { return .radio }
        if isCatalog(itemId) { return .catalog }
        return nil
    }

    /// The two music servers' namespaces, for the questions that go across
    /// both: a single song, and a download that holds songs.
    static let subsonicNamespace = "sub:"
    static let jellyfinNamespace = "jf:"
    static let musicServerNamespaces = [subsonicNamespace, jellyfinNamespace]

    /// The podcast namespaces: a feed's own episodes and the library
    /// server's podcast episodes.
    static let podcastNamespaces = ["rss:", "abspod:"]
    /// The radio namespace.
    static let radioNamespace = "radio:"
    /// The namespace of the files imported on this device.
    static let localNamespace = "local:"

    /// A single song of a music server (`sub:song:…`, `jf:song:…`).
    static func isServerSong(_ itemId: String) -> Bool {
        musicServerNamespaces.contains { itemId.hasPrefix($0 + "song:") }
    }

    /// A playlist of a music server (`sub:playlist:…`, `jf:playlist:…`).
    static func isServerPlaylist(_ itemId: String) -> Bool {
        musicServerNamespaces.contains { itemId.hasPrefix($0 + "playlist:") }
    }

    /// The server namespace of an album or server playlist, nil for
    /// anything else.
    static func songHolderNamespace(_ itemId: String) -> String? {
        musicServerNamespaces.first { namespace in
            itemId.hasPrefix(namespace + "album:") || itemId.hasPrefix(namespace + "playlist:")
        }
    }

    /// The song id a server gives inside one of its albums or playlists.
    static func serverSongId(namespace: String, rawId: String) -> String { namespace + "song:" + rawId }
}
