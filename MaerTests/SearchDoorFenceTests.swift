// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import OSLog
@testable import Maer

/// Every hit leads somewhere, and a question of the deck that failed says
/// so, with its reason in the log and a way to ask again. That the search
/// page asks no source itself is a fence over the sources.
struct SearchDoorFenceTests {
    @Test("Every hit kind has a named destination")
    func everyKindHasATarget() {
        // No chance result: the rule is exhaustive over the kind, and
        // this case runs each one once, so that a new kind does not lead
        // silently nowhere.
        let lookups = SearchLookups(item: { _ in true }, catalogHasParts: { _ in false },
                                    catalogKnows: { _ in true }, artistId: { _ in "a1" },
                                    artistKnown: { _ in true })
        for kind in SearchResult.Kind.allCases {
            let result = SearchResult(id: "id", kind: kind, title: "T")
            #expect(SearchRouting.target(for: result, lookups: lookups) != .unavailable,
                    "eine Trefferart ohne Ziel: \(kind.rawValue)")
        }
    }

    /// The code without comment lines. A fence that searches raw text
    /// would otherwise trip on the rationale that explains why the grip is gone.
    static func code(in text: String) -> String {
        text.components(separatedBy: "\n").filter {
            let trimmed = $0.trimmingCharacters(in: .whitespaces)
            return !trimmed.hasPrefix("//") && !trimmed.hasPrefix("///")
        }.joined(separator: "\n")
    }

    struct Refused: Error {}

    /// The lines the door wrote about a question since then.
    private static func lines(_ question: String, since: Date) throws -> [OSLogEntryLog] {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        return try store.getEntries(at: store.position(date: since)).compactMap { $0 as? OSLogEntryLog }
            .filter { $0.subsystem == AppLogSubsystem.value && $0.composedMessage.hasPrefix("SEARCH deck question=\(question) failed reason=") }
    }

    /// Measured before: the artist drill stood empty without a server and
    /// without a word, and so did the playlists and the genre shows.
    @Test("a failed question of the deck is no empty list, and its page says so in one sentence with the question to ask again")
    func aFailureIsNoEmptyList() async throws {
        let genre = try #require(PodcastGenres.curated.first)
        #expect(await SearchDoor.artists(ask: { [] })?.isEmpty == true, "none is an answer")
        #expect(await SearchDoor.playlists(ask: { [] })?.isEmpty == true)
        #expect(await SearchDoor.topShows(genreId: 1, ask: { _, _ in [] })?.isEmpty == true)

        let artists = await SearchDoor.artists(ask: { throw Refused() })
        let playlists = await SearchDoor.playlists(ask: { throw Refused() })
        let shows = await SearchDoor.topShows(genreId: 1, ask: { _, _ in throw Refused() })
        #expect(artists == nil && playlists == nil && shows == nil, "a failed question turned into an empty list")

        guard case .failed(let title, let sentence, .artists) = SearchDeckDrill.ofArtists(artists.map { _ in [] }) else {
            Issue.record("the failed artists stand empty"); return
        }
        #expect(title == String(localized: "Artists") && sentence == String(localized: "Artists could not be loaded."))
        guard case .failed(_, let lists, .playlists) = SearchDeckDrill.playlistsFailed else {
            Issue.record("the failed playlists ask another question again"); return
        }
        #expect(lists == String(localized: "Playlists could not be loaded."))
        guard case .failed(let name, let missing, .podcastGenre(let again)) = SearchDeckDrill.ofShows(shows, of: genre) else {
            Issue.record("the failed shows stand empty"); return
        }
        #expect(name == genre.title && again == genre && missing == String(localized: "Shows could not be loaded."))
        guard case .artists(_, let none) = SearchDeckDrill.ofArtists([]), none.isEmpty,
              case .catalogShows(_, let empty, _) = SearchDeckDrill.ofShows([], of: genre), empty.isEmpty else {
            Issue.record("an empty answer reads as a failure"); return
        }
    }

    @Test("the door logs every failed question with its reason")
    func aFailureIsLogged() async throws {
        let since = Date()
        _ = await SearchDoor.artists(ask: { throw URLError(.timedOut) })
        _ = await SearchDoor.playlists(ask: { throw URLError(.timedOut) })
        _ = await SearchDoor.topShows(genreId: 1, ask: { _, _ in throw URLError(.timedOut) })
        for question in ["artists", "playlists", "genreShows"] {
            let lines = try Self.lines(question, since: since)
            #expect(lines.contains { $0.level == .error && $0.composedMessage.hasSuffix("reason=\(FailureReason.of(URLError(.timedOut)))") },
                    "\(question) fails without a line that names the reason")
        }
    }
}
#endif
