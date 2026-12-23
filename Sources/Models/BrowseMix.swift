// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The Browse double row on Start: three shares (the free audiobooks and
/// radio plays, the recommendations, the free music) mixed rank by rank.
/// The rule is pure so the row and its witnesses ask the same thing.
nonisolated enum BrowseMix {
    /// The shares in the order Start mixes them: an audiobook first (the
    /// book share opens with one, `CatalogMix.alternating`), then a show,
    /// then music, so the first three tiles show the three kinds as far as
    /// they are switched on.
    enum Share: String, CaseIterable, Sendable {
        case books, recommended, music
    }

    /// The placeholder of a tile of the music share. A work not started yet
    /// has no form; this share is music.
    static func musicPlaceholder(for id: String, started: ProgressMark.StartedForm?) -> String {
        MediaFamily.placeholderSymbol(for: id, markedForm: started ?? .album)
    }

    /// The shares in `Share` order, from what each one holds.
    static func startShares<T>(recommended: [T], music: [T], books: [T]) -> [[T]] {
        Share.allCases.map { share in
            switch share {
            case .books: books
            case .recommended: recommended
            case .music: music
            }
        }
    }

    /// Rank by rank: the first of every share, then the second, and so
    /// on. An empty share falls away by itself; a share switched off is
    /// handed in empty. The limit caps the row, the page holds the rest.
    static func interleave<T>(_ shares: [[T]], limit: Int) -> [T] {
        RoundRobin.merge(shares, limit: limit)
    }

    /// Tiles with an identity: one that two shares both carry stands once,
    /// where it came first; two tiles of one identity confuse the row.
    static func interleave<T: Identifiable>(_ shares: [[T]], limit: Int) -> [T] where T.ID == String {
        RoundRobin.merge(shares, limit: limit, key: \.id)
    }

    /// The double row's columns: two tiles each, filled top then bottom,
    /// so the mix reads down each column and on to the next.
    static func columns<T>(_ tiles: [T]) -> [[T]] {
        stride(from: 0, to: tiles.count, by: 2).map { Array(tiles[$0..<min($0 + 2, tiles.count)]) }
    }

    /// Whether the row marks each tile with its kind: only where it holds
    /// more than one kind. A row of one kind (a tab's lanes, a Start row
    /// with one share left) says nothing a glyph would add. A tile of no
    /// known kind does not count.
    static func marksKinds<Kind: Hashable>(_ kinds: [Kind?]) -> Bool {
        Set(kinds.compactMap { $0 }).count > 1
    }

    /// Why a share that is switched on stands empty on Start, for the log
    /// line. nil while it is off or has tiles.
    static func dropReason(_ share: Share, enabled: Bool, isEmpty: Bool, failure: String?) -> String? {
        guard enabled, isEmpty else { return nil }
        return "\(share.rawValue): \(failure ?? "no tiles")"
    }
}

/// The sections of the Browse page: every foreign catalog and directory
/// the app browses, each pointing at its existing page. The radio catalog
/// is not part of it (it has its own tab).
nonisolated enum BrowseSection: String, CaseIterable, Identifiable, Sendable {
    // The page's order: the books first (an audiobook catalogue leads),
    // then the shows, then the music, as on Start.
    case librivox, gutenberg, archiveBooks, oldTimeRadio
    case recommendations, charts, publicFeeds, independentFeeds
    case classical, netlabels, oldRecords, jamendo, musopen, gutenbergMusic

    enum Group: String, CaseIterable, Identifiable, Sendable {
        case books, podcasts, music
        var id: String { rawValue }
    }

    var id: String { rawValue }

    /// The area a section belongs to. The feeds of public broadcasters and
    /// independent studios are shows to subscribe to, so they stand with
    /// the podcasts.
    var group: Group {
        switch self {
        case .recommendations, .charts, .publicFeeds, .independentFeeds: .podcasts
        case .classical, .netlabels, .oldRecords, .jamendo, .musopen, .gutenbergMusic: .music
        case .librivox, .gutenberg, .archiveBooks, .oldTimeRadio: .books
        }
    }

    /// The foreign sources the section's page asks. Empty for the curated
    /// feeds: they are content the app names, always shown.
    var sourceKeys: [String] {
        switch self {
        case .recommendations: ["appleCatalog", "podcastIndex"]
        case .charts: ["appleCatalog"]
        case .classical, .netlabels, .oldRecords, .archiveBooks, .oldTimeRadio: ["internetArchive"]
        case .jamendo: ["jamendo"]
        case .musopen: ["musopen"]
        case .librivox: ["librivox"]
        case .gutenberg, .gutenbergMusic: ["gutenberg"]
        case .publicFeeds, .independentFeeds: []
        }
    }

    /// The sections shown: those whose page may ask any of its sources,
    /// the same question the pages themselves ask.
    static func shown(isAllowed: (String) -> Bool) -> [BrowseSection] {
        allCases.filter { $0.sourceKeys.isEmpty || $0.sourceKeys.contains(where: isAllowed) }
    }

    /// The sections of one area, or every section without one (Start).
    static func shown(in area: Group?, isAllowed: (String) -> Bool) -> [BrowseSection] {
        shown(isAllowed: isAllowed).filter { area == nil || $0.group == area }
    }

    /// The page's two columns in a wide window: the first half (the odd
    /// one with it) before the fold, the rest after it, in page order.
    static func columns(_ sections: [BrowseSection]) -> (leading: [BrowseSection], trailing: [BrowseSection]) {
        let cut = (sections.count + 1) / 2
        return (Array(sections.prefix(cut)), Array(sections.dropFirst(cut)))
    }

    /// The areas that run on from the leading column into the trailing one.
    /// The trailing column keeps their title's room without showing it, so
    /// no title stands twice side by side and the lanes stay level.
    static func continuedGroups(leading: [BrowseSection], trailing: [BrowseSection]) -> Set<Group> {
        Set(leading.map(\.group)).intersection(trailing.map(\.group))
    }
}

/// The covers of a source's tile on the Browse page: the mosaic of the
/// lists, from the first covers its content shows. A feed that brings no
/// image of its own shows the image fetched from it, as its tile does.
nonisolated enum BrowseSourceCovers {
    /// Where one title of the source has its cover: a known address (nil
    /// when the title has none), or the feed its image is fetched from.
    enum Candidate: Equatable, Sendable {
        case cover(URL?)
        case feed(String)
    }

    /// A show's cover, the one its tile draws (`RecommendationTile`): its
    /// own image, or without one the image of its feed.
    static func candidate(artworkURL: String?, feedURL: String) -> Candidate {
        guard let artworkURL else { return .feed(feedURL) }
        return .cover(URL(string: artworkURL))
    }

    /// The first covers of the source, each once, in order, as many as
    /// the mosaic has fields. `fetched` holds the feeds asked so far; a
    /// feed known to have no image holds nil and is passed over, one not
    /// asked yet shows nothing yet.
    static func covers(_ candidates: [Candidate], fetched: [String: URL?]) -> [URL] {
        var shown: [URL] = []
        for candidate in candidates where shown.count < PlaylistPresentation.mosaicSlots {
            let url: URL? = switch candidate {
            case .cover(let url): url
            case .feed(let feed): fetched[feed] ?? nil
            }
            if let url, !shown.contains(url) { shown.append(url) }
        }
        return shown
    }

    /// The feeds still to ask for the mosaic: those before its fields are
    /// full, counting a feed not asked yet as a cover to come. A feed that
    /// answered without an image is not asked again; the next one is.
    static func feedsToFetch(_ candidates: [Candidate], fetched: [String: URL?]) -> [String] {
        var filled: [URL] = []
        var asked: [String] = []
        for candidate in candidates where filled.count + asked.count < PlaylistPresentation.mosaicSlots {
            switch candidate {
            case .cover(let url):
                if let url, !filled.contains(url) { filled.append(url) }
            case .feed(let feed):
                if let answer = fetched[feed] {
                    if let url = answer, !filled.contains(url) { filled.append(url) }
                } else if !asked.contains(feed) {
                    asked.append(feed)
                }
            }
        }
        return asked
    }

    /// The glyph of a tile whose source shows no cover yet.
    static func glyph(for group: BrowseSection.Group) -> String {
        switch group {
        case .books: "book.closed"
        case .podcasts: "waveform.and.mic"
        case .music: "music.note.list"
        }
    }
}

/// The Browse offer of a media tab: which area of the Browse page it
/// carries, and in which form. Without a server of the area the tab shows
/// the area's sections under "From open catalogs"; with one they fold into
/// the one Browse row under the own library. Radio has its own catalog,
/// Start mixes every area.
nonisolated enum TabBrowse {
    enum Form: Equatable, Sendable {
        /// The area's sections, each with its tiles.
        case sections
        /// The one Browse row, its lanes interleaved.
        case row
    }

    static func area(for tab: MediaType) -> BrowseSection.Group? {
        switch tab {
        case .audiobooks: .books
        case .music: .music
        case .podcasts: .podcasts
        case .home, .radio: nil
        }
    }

    /// The server of the area: Audiobookshelf for books, a music server for
    /// music, an Audiobookshelf podcast library for podcasts.
    static func hasServer(for tab: MediaType, absSignedIn: Bool,
                          musicServer: Bool, absPodcasts: Bool) -> Bool {
        switch tab {
        case .audiobooks: absSignedIn
        case .music: musicServer
        case .podcasts: absSignedIn && absPodcasts
        case .home, .radio: false
        }
    }

    /// The tab's own stock decides its Browse: the server of the area for
    /// books and music, where the server is the stock; for podcasts also
    /// a subscription, because shows are followed without any server.
    static func hasStock(for tab: MediaType, absSignedIn: Bool, musicServer: Bool,
                         absPodcasts: Bool, podcastShows: Int) -> Bool {
        let server = hasServer(for: tab, absSignedIn: absSignedIn, musicServer: musicServer, absPodcasts: absPodcasts)
        return tab == .podcasts ? server || podcastShows > 0 : server
    }

    /// Whether the audiobooks tab draws its offer from outside: the catalog
    /// row's switch holds in both forms. The one row hides with its last
    /// source; the sections each ask theirs.
    static func showsBooksOffer(_ form: Form, rowVisible: Bool, anySourceActive: Bool) -> Bool {
        switch form {
        case .row: rowVisible && anySourceActive
        case .sections: rowVisible
        }
    }

    /// With stock of its own the one Browse row, without any the sections.
    static func form(hasStock: Bool) -> Form {
        hasStock ? .row : .sections
    }
}
