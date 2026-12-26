// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// "Load older episodes": what a feed names and the server does not hold.
/// The feed's own handles say which episode is which; a daily show gives
/// every episode the same title.
struct ABSAvailableEpisodesTests {
    /// One episode as the server and the feed write it.
    nonisolated struct Episode: Sendable {
        var title: String
        var guid: String?
        var enclosure: String?

        func json(id: String? = nil) -> String {
            var fields = [#""title":"\#(title)","publishedAt":1000,"duration":600"#]
            if let id { fields.append(#""id":"\#(id)""#) }
            if let guid { fields.append(#""guid":"\#(guid)""#) }
            if let enclosure { fields.append(#""enclosure":{"url":"https://media.example.com/\#(enclosure).mp3"}"#) }
            return "{\(fields.joined(separator: ","))}"
        }
    }

    nonisolated struct Case: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var held: Episode
        var feed: [Episode]
        /// The enclosures offered.
        var offered: [String]
    }

    nonisolated static let cases = [
        Case(testDescription: "another episode of the same title",
             held: Episode(title: "News", guid: "g-1", enclosure: "1"),
             feed: [Episode(title: "News", guid: "g-1", enclosure: "1"), Episode(title: "News", guid: "g-2", enclosure: "2")],
             offered: ["2"]),
        Case(testDescription: "another title, the same guid",
             held: Episode(title: "Before", guid: "g-1", enclosure: "1"),
             feed: [Episode(title: "After", guid: "g-1", enclosure: "1-new")], offered: []),
        Case(testDescription: "another title and guid, the same file",
             held: Episode(title: "Before", guid: "g-1", enclosure: "1"),
             feed: [Episode(title: "After", guid: "g-new", enclosure: "1")], offered: []),
        Case(testDescription: "a feed without guids tells its episodes by their files",
             held: Episode(title: "News", guid: "g-1", enclosure: "1"),
             feed: [Episode(title: "News", enclosure: "1"), Episode(title: "News", enclosure: "2")], offered: ["2"]),
        Case(testDescription: "without a handle on the server the title tells",
             held: Episode(title: "News"),
             feed: [Episode(title: "News", guid: "g-1", enclosure: "1"), Episode(title: "Other", guid: "g-2", enclosure: "2")],
             offered: ["2"]),
        Case(testDescription: "with no handle both name, the title tells",
             held: Episode(title: "News", guid: "g-1"),
             feed: [Episode(title: "News", enclosure: "1"), Episode(title: "Other", enclosure: "2")], offered: ["2"]),
        Case(testDescription: "a feed entry without a file is none to load",
             held: Episode(title: "News", guid: "g-1", enclosure: "1"),
             feed: [Episode(title: "Text", guid: "g-2")], offered: []),
    ]

    @Test("an episode of the feed is offered when the server does not hold that very episode",
          .ownStores, .timeLimit(.minutes(1)), arguments: cases)
    func offersWhatTheServerLacks(_ one: Case) async throws {
        let server = try await PodcastServerStandIn.start(shows: ["daily"])
        defer { server.stop() }
        server.change {
            $0.heldEpisodes = one.held.json(id: "ep1")
            $0.feedEpisodes = "[\(one.feed.map { $0.json() }.joined(separator: ","))]"
        }
        let provider = server.provider()
        await provider.refresh()
        let show = try #require(provider.shows.first, "the precondition: the show was read")
        try #require(show.episodes.map(\.title) == [one.held.title], "the precondition: the server holds the one episode")
        let offered = try #require(await provider.availableEpisodes(for: show).value)
        #expect(offered.map(\.enclosureUrl) == one.offered.map { "https://media.example.com/\($0).mp3" })
    }
}
#endif
