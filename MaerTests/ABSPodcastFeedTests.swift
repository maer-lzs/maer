// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The picture the server reports for a feed goes along when a show is
/// created on Audiobookshelf.
struct ABSPodcastFeedTests {
    /// The answer of `POST /api/podcasts/feed` in the server's shape
    /// (`podcastUtils.js`, Audiobookshelf 2.37): the picture is `image`.
    static let serverAnswer = Data("""
    {"podcast":{"metadata":{"title":"Ein Feed","author":"Jemand","description":"Worum es geht",
    "releaseDate":"2026-01-01","genres":["Kunst"],"language":"de","explicit":"false",
    "podcastType":"episodic","image":"https://feed.example.lan/cover.jpg",
    "feedUrl":"https://feed.example.lan/rss","itunesPageUrl":"","itunesId":"","itunesArtistId":"",
    "type":"episodic"},"episodes":[]}}
    """.utf8)

    @Test("the picture from the server's answer goes along when a show is created")
    func theServersPictureGoesAlong() throws {
        let metadata = try JSONDecoder().decode(PodcastFeedResponse.self, from: Self.serverAnswer).podcast.metadata
        #expect(metadata.image == "https://feed.example.lan/cover.jpg", "the picture under the server's name was not read")
        #expect(metadata.title == "Ein Feed" && metadata.feedUrl == "https://feed.example.lan/rss")
    }

    @Test("the measured answer of the server carries the picture under image")
    func theMeasuredAnswerCarriesThePicture() throws {
        // A measured answer of the test server, byte for byte; it is no
        // shared case file, so it lives beside them, not among them.
        let data = try CorpusFixture.data("podcast_feed", ext: "json", subdirectory: "ServerAnswers/abs")
        let metadata = try JSONDecoder().decode(PodcastFeedResponse.self, from: data).podcast.metadata
        #expect(metadata.image == "http://host.docker.internal:13379/cover.jpg")
        #expect(metadata.title == "Stille-Funk")
    }

    @Test("creating a show and the catch-up carry the feed's picture; a picture the caller names goes before it",
          .ownStores, .timeLimit(.minutes(1)), arguments: [nil, "https://pictures.example.com/chosen.jpg"] as [String?])
    @MainActor
    func creationAndFollowUpCarryIt(chosen: String?) async throws {
        let server = try await PodcastServerStandIn.start(shows: ["new"])
        defer { server.stop() }
        let provider = server.provider()
        let failure = await provider.subscribeOnServer(feedURL: "\(PodcastServerStandIn.feed)?show=new", coverURL: chosen)
        #expect(failure == nil, "\(failure ?? "")")
        let picture = "https://pictures.example.com/feed.jpg"
        let created = try #require(server.bodies("POST", "/api/podcasts").first)
        #expect(created.value(forKeyPath: "media.metadata.imageUrl") as? String == picture, "the creation sends another picture: \(created)")
        let covers = server.bodies("POST", "/api/items/new/cover").compactMap { $0["url"] as? String }
        #expect(covers == [chosen ?? picture], "the follow-up lost the picture: \(covers)")
    }
}
#endif
