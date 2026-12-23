// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A letter block of the alphabetical book raster, with the anchor the
/// A to Z rail jumps to.
nonisolated struct SearchDeckLetterSection {
    let letter: String
    var entries: [LibraryEntry]
}

/// Everything the browse deck derives from the own stock, built in ONE
/// pass off the main thread. Grouping and ICU sorts over every book,
/// show and album are expensive enough to be visible as a stall, so they
/// run once per content change and never per body evaluation.
nonisolated struct SearchDeck {
    var authorGroups: [(name: String, entries: [LibraryEntry])] = []
    var genreGroups: [(name: String, entries: [LibraryEntry])] = []
    var seriesGroups: [(name: String, entries: [LibraryEntry])] = []
    var letterSections: [SearchDeckLetterSection] = []
    var shows: [PodcastShow] = []
    /// The lock of each show by its feed, the answer of the one question
    /// (`PodcastSubscriptions.lock(feedURL:)`), asked by the door per build.
    var locks: [String: FeedLock] = [:]
    var albums: [LibraryItem] = []
    /// What the music source answered about its artists, nil while it has
    /// not answered. It travels WITH the deck so the view holds one state
    /// for the deck instead of two.
    var artistCount: Int?

    /// The stock behind each entry point, for the tile rule.
    var counts: SearchDeckCounts {
        SearchDeckCounts(authors: authorGroups.count, series: seriesGroups.count,
                         genres: genreGroups.count, shows: shows.count,
                         albums: albums.count, artists: artistCount)
    }

    static func build(entries: [LibraryEntry], shows: [PodcastShow],
                      albums: [LibraryItem]) -> SearchDeck {
        var deck = SearchDeck()
        // The same groups the page of a kind lists (`LibraryViewModel.groups`).
        deck.authorGroups = LibraryViewModel.groups(.authors, of: entries)
        deck.genreGroups = LibraryViewModel.groups(.genres, of: entries)
        deck.seriesGroups = LibraryViewModel.groups(.series, of: entries)
        // In the system's sort; the letters follow it, none twice
        // (`LetterSections`), no letter start lands in "#".
        let sorted = entries.sorted {
            $0.item.title.localizedCaseInsensitiveCompare($1.item.title) == .orderedAscending
        }
        var sections: [SearchDeckLetterSection] = []
        for (entry, letter) in zip(sorted, LetterSections.letters(of: sorted.map(\.item.title))) {
            if let last = sections.indices.last, sections[last].letter == letter {
                // In place: a copy of the section per entry was quadratic.
                sections[last].entries.append(entry)
            } else {
                sections.append(SearchDeckLetterSection(letter: letter, entries: [entry]))
            }
        }
        deck.letterSections = sections
        deck.shows = shows.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        deck.albums = albums.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        return deck
    }
}

/// The in-page drill levels of the deck. The stack itself is view state,
/// because it is navigation; what a level HOLDS and what it is called is
/// data and lives here. The groups of the own library are no level here:
/// they are a page (`LibraryListRoute.groups`), the same the books tab opens.
nonisolated enum SearchDeckDrill {
    case artists(title: String, artists: [MusicArtist])
    /// Catalog shows of ONE podcast genre, with an honesty line when the
    /// directory answered short.
    case catalogShows(title: String, results: [SearchResult], footer: String? = nil)
    /// A drill whose source could not answer: one sentence instead of an
    /// empty page, which would read as "there is nothing", and what to ask
    /// again when the person tries once more.
    case failed(title: String, sentence: String, retry: SearchDeckRetry)

    var title: String {
        switch self {
        case .artists(let title, _), .catalogShows(let title, _, _), .failed(let title, _, _):
            return title
        }
    }
}

extension SearchDeckDrill {
    /// The drill of the artists, from the door's answer: nil says that the
    /// source could not answer.
    static func ofArtists(_ artists: [MusicArtist]?) -> SearchDeckDrill {
        let title = String(localized: "Artists")
        if let artists { return .artists(title: title, artists: artists) }
        return .failed(title: title, sentence: String(localized: "Artists could not be loaded."), retry: .artists)
    }

    /// The playlists did not come; a list that came has a page of its own.
    static var playlistsFailed: SearchDeckDrill {
        .failed(title: String(localized: "Playlists"), sentence: String(localized: "Playlists could not be loaded."),
                retry: .playlists)
    }

    /// The drill of one podcast genre. Nil says that the directory did not
    /// answer: that is not "no shows".
    static func ofShows(_ hits: [PodcastSearchResult]?, of genre: PodcastGenre) -> SearchDeckDrill {
        guard let hits else {
            return .failed(title: genre.title, sentence: String(localized: "Shows could not be loaded."),
                           retry: .podcastGenre(genre))
        }
        return .catalogShows(title: genre.title, results: hits.map { hit in
            SearchResult(id: hit.feedURL, kind: .catalogShow, title: hit.title,
                         subtitle: hit.author,
                         coverURL: hit.artworkURL.flatMap(URL.init(string:)))
        })
    }
}

/// The question a failed drill asks again.
nonisolated enum SearchDeckRetry {
    case artists
    case playlists
    case podcastGenre(PodcastGenre)
}
