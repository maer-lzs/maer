// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Which media family an item id belongs to. The ONE place that maps a
/// namespace to a kind.
///
/// Every case is defined POSITIVELY. The book case used to be the leftover
/// ("everything that is not podcast, music or radio"), so the four catalogue
/// namespaces silently counted as books: tapping the player title sent a
/// netlabel album to the audiobook tab and opened a detail page for an item
/// the audiobook library does not know. No error, no log, an empty screen.
///
/// A namespace that is not listed here is `.unknown`. That is deliberate and
/// must stay visible: an unknown family gets no affordance that leads nowhere,
/// and it is logged where it surfaces.
nonisolated enum MediaFamily: String, CaseIterable, Sendable {
    case book
    case podcast
    case music
    case radio
    /// Free catalogues (LibriVox, Internet Archive, Jamendo, Gutenberg). One
    /// family, because their pages are the same: an item resolves to its
    /// catalogue page, whether it is a reading, a radio play or an album.
    case catalog
    case unknown

    /// The namespaces each family owns. Books carry no prefix of their own
    /// (Audiobookshelf ids are bare), which is exactly why they may not be the
    /// fallback. See `of(_:)`.
    static func prefixes(for family: MediaFamily) -> [String] {
        switch family {
        case .podcast: return ItemNamespace.podcastNamespaces
        case .music:   return ItemNamespace.musicServerNamespaces
        case .radio:   return [ItemNamespace.radioNamespace]
        case .catalog: return [FreeCatalog.librivoxPrefix, FreeCatalog.archivePrefix,
                               FreeCatalog.jamendoPrefix, FreeCatalog.gutenbergPrefix,
                               MusopenCatalog.prefix]
        case .book:    return [ItemNamespace.localNamespace]
        case .unknown: return []
        }
    }

    /// The server namespaces whose family depends on the KIND in the id
    /// (`jf:book:…` is a book, `jf:album:…` music). The namespace alone said
    /// "music" for every Jellyfin id, so a Jellyfin audiobook took the music
    /// tools, the music title buttons and the music placeholder. Every kind
    /// the providers hand out is listed; a kind that is not is `.unknown`,
    /// visible, never quietly music. `sub:album:` stays music here: a
    /// Booksonic album can be a book, and which one only its download
    /// knows (`DownloadKind`).
    static let serverKinds: [String: [String: MediaFamily]] = [
        ItemNamespace.jellyfinNamespace: ["album": .music, "song": .music, "playlist": .music, "artist": .music,
                "book": .book, "books": .book],
        ItemNamespace.subsonicNamespace: ["album": .music, "song": .music, "playlist": .music, "artist": .music],
    ]

    /// The ONE positive membership test of the BOOKS tab's library rows
    /// (Continue, Recently Added, Rediscover, full pages. Every surface that
    /// shows "my audiobook library" asks HERE, never re-derives).
    ///
    /// The catalog family is one family, its members are not: `lv:` are
    /// readings (books), `jam:` and `mso:` are music by type, `lva:` and
    /// `gut:` are mixed and decide per item. A song-addressed id (`lva:x#i`)
    /// is a track (music), a whole work follows its started FORM (a Gutenberg
    /// music work starts as an album, `GutenbergMusic.startedForm`); without
    /// a form the book side is the honest home (the catalog's origin).
    /// `.unknown` is never quietly filed. Callers log it where it surfaces.
    static func booksTabMember(_ id: String,
                               markedForm: ProgressMark.StartedForm?) -> Bool {
        switch of(id) {
        case .book: return true
        case .podcast, .music, .radio, .unknown: return false
        case .catalog:
            if id.hasPrefix(FreeCatalog.jamendoPrefix) || id.hasPrefix(MusopenCatalog.prefix) { return false }
            if id.hasPrefix(FreeCatalog.archivePrefix) {
                if CatalogSongID.isSong(id) { return false }
                return markedForm != .album
            }
            if id.hasPrefix(FreeCatalog.gutenbergPrefix) { return markedForm != .album }
            return true
        }
    }

    /// Music by FORM, the way the player's tools decide it: the music
    /// family, or a catalogue item that is not a reading (an album, a song).
    static func isMusicByForm(_ id: String, markedForm: ProgressMark.StartedForm? = nil) -> Bool {
        switch of(id) {
        case .music: return true
        case .catalog: return !booksTabMember(id, markedForm: markedForm)
        default: return false
        }
    }

    /// The cover placeholder of an id, by POSITIVE assignment: every family
    /// names its symbol, a catalogue item follows its form (a reading is a
    /// book, a Jamendo album or an archive track is music), and an id no
    /// family knows gets the neutral waveform instead of a book. The rule
    /// used to be "podcast? music? else book", so radio, Jellyfin music and
    /// archive music all showed a book. The ONE place every surface asks.
    static func placeholderSymbol(for id: String, markedForm: ProgressMark.StartedForm? = nil) -> String {
        kind(for: id, markedForm: markedForm)?.systemImage ?? "waveform"
    }

    /// The kind an id shows as, by the same positive assignment: the
    /// placeholder and the kind mark of a mixed row (`KindGlyph`) ask
    /// here, so they never disagree. nil for an id no family knows.
    static func kind(for id: String, markedForm: ProgressMark.StartedForm? = nil) -> MediaType? {
        // A show in a folder is no episode and no family of its own; it
        // shows as podcasts, so its folder stands in the Podcasts tab.
        if id.hasPrefix(ItemNamespace.folderShowPrefix) { return .podcasts }
        switch of(id) {
        case .radio: return .radio
        case .podcast: return .podcasts
        case .music: return .music
        case .book: return .audiobooks
        case .catalog: return isMusicByForm(id, markedForm: markedForm) ? .music : .audiobooks
        case .unknown: return nil
        }
    }

    /// How many of these ids are music. ONE rule, because the number stands
    /// on two surfaces now (the music tab's Downloaded tile and the search
    /// deck's), and a count that comes out differently in two places is a
    /// defect of its own, not a detail.
    static func musicCount(in ids: some Sequence<String>) -> Int {
        ids.reduce(into: 0) { total, id in if of(id) == .music { total += 1 } }
    }

    static func of(_ id: String) -> MediaFamily {
        for (namespace, kinds) in serverKinds where id.hasPrefix(namespace) {
            let rest = id.dropFirst(namespace.count)
            guard let colon = rest.firstIndex(of: ":") else { return .unknown }
            return kinds[String(rest[..<colon])] ?? .unknown
        }
        for family in allCases where family != .unknown {
            if prefixes(for: family).contains(where: { id.hasPrefix($0) }) { return family }
        }
        // A bare id is an Audiobookshelf item. The only family without a
        // namespace of its own. Anything that carries an UNKNOWN namespace is
        // not quietly filed here.
        return id.contains(":") ? .unknown : .book
    }
}
