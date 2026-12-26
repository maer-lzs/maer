// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// THE shared wire-corpus (`Fixtures/WireCorpus`). The five canonical broken
/// server answers (captive-portal HTML, half JSON, empty body, foreign JSON,
/// foreign array) run against every client's decode layer. Contract per the
/// badPayload-Lehre: "connection went weird" must THROW (or land in a visible
/// error state), never decay to a silent empty list. Where a client
/// deliberately tolerates a shape, the case documents it.
struct WireCorpusTests {

    private func fixture(_ name: String, ext: String) throws -> Data {
        try CorpusFixture.data(name, ext: ext, subdirectory: "WireCorpus")
    }

    // MARK: - HTTP 200 + well-formed XML that is NOT a feed

    /// The real answer podcastle.org/feed/podcast/ gave on 09.08., frozen:
    /// `<error><code>wp_die</code><title>Database Error</title>`. The parser
    /// used to build a subscribable show out of it (title "Database Error",
    /// subscribe button) because the document was well-formed and had a
    /// title. Well-formedness is not feed-ness.
    @Test("wp_die error page is NOT a feed (root element decides)")
    func wpDieErrorPageIsNotAFeed() throws {
        let data = try CorpusFixture.data("wp-die-error", ext: "xml", subdirectory: "WireCorpus")
        let show = RSSFeedParser(feedURL: "https://podcastle.org/feed/podcast/").parse(data)
        #expect(show == nil, "an error page must not become a show")
    }

    @Test("a feed root is still accepted (no over-blocking)")
    func realFeedStillParses() throws {
        let data = try CorpusFixture.data("minimal-valid", ext: "xml", subdirectory: "RSSEdgeCorpus")
        let show = RSSFeedParser(feedURL: "https://example.invalid/feed").parse(data)
        #expect(show != nil)
        #expect(!(show?.episodes.isEmpty ?? true))
    }

    /// The broken answers every client must refuse.
    nonisolated enum Broken: String, CaseIterable, Sendable {
        case portal = "portal.html", half = "half.json", empty = "empty.json", foreign = "foreign.json"
    }

    private func body(_ broken: Broken) throws -> Data {
        let parts = broken.rawValue.split(separator: ".").map(String.init)
        return try fixture(parts[0], ext: parts[1])
    }

    // MARK: Radio Browser (decode failures throw → mirror failover)

    @Test("RadioBrowser states: every broken body throws (no silent empty region list)", arguments: Broken.allCases)
    func radioStatesThrow(_ broken: Broken) throws {
        let data = try body(broken)
        #expect(throws: (any Error).self) { _ = try RadioBrowserClient.decodeStates(data) }
    }

    /// A foreign ARRAY decodes to entries without a name and filters to []:
    /// an array answer is shape-compatible. A whole answer gives its states.
    @Test("RadioBrowser states: a whole answer is read, a foreign array gives no state")
    func radioStatesRead() throws {
        let whole = try RadioBrowserClient.decodeStates(Data(#"[{"name": "Bavaria", "stationcount": 12}, {"name": ""}]"#.utf8))
        #expect(whole.map(\.name) == ["Bavaria"] && whole.first?.stationCount == 12)
        let foreignArray = try fixture("foreign-array", ext: "json")
        #expect(try RadioBrowserClient.decodeStates(foreignArray).isEmpty)
    }

    @Test("RadioBrowser countries: every broken body throws, a whole answer is read", arguments: Broken.allCases)
    func radioCountriesThrow(_ broken: Broken) throws {
        let data = try body(broken)
        #expect(throws: (any Error).self) { _ = try RadioBrowserClient.decodeCountries(data) }
        let whole = try RadioBrowserClient.decodeCountries(Data(#"[{"name": "Austria", "iso_3166_1": "AT"}]"#.utf8))
        #expect(whole.map(\.iso_3166_1) == ["AT"])
    }

    // MARK: gpodder (hardened earlier. The corpus pins it)

    @Test("gpodder parseSubscriptions: every broken body and the foreign array are badPayload, a whole answer is read",
          arguments: Broken.allCases.map(\.rawValue) + ["foreign-array.json"])
    func gpodderSubscriptionsThrow(_ file: String) throws {
        let parts = file.split(separator: ".").map(String.init)
        let data = try fixture(parts[0], ext: parts[1])
        let error = #expect(throws: GPodderError.self) { _ = try GPodderClient.parseSubscriptions(data) }
        guard case .badPayload = error else {
            Issue.record("another error than badPayload: \(String(describing: error))")
            return
        }
        #expect(try GPodderClient.parseSubscriptions(Data(#"["https://a.example/feed"]"#.utf8)) == ["https://a.example/feed"])
    }

    // MARK: Subsonic envelope (decode inside `get`. Throws by construction)

    @Test("Subsonic envelope: every broken body fails the decode (client error path, not empty)", arguments: Broken.allCases)
    func subsonicEnvelopeThrows(_ broken: Broken) throws {
        let data = try body(broken)
        #expect(throws: (any Error).self) { _ = try JSONDecoder().decode(SubsonicEnvelope.self, from: data) }
        let whole = try JSONDecoder().decode(SubsonicEnvelope.self, from: Data(#"{"subsonic-response": {"status": "ok"}}"#.utf8))
        #expect(whole.subsonicResponse.status == "ok")
    }

    /// Funkwhale 1.2.10 sends every id as a NUMBER (measured on a live
    /// server: id, artistId, albumId in getArtists, getAlbumList2,
    /// getAlbum, search3). One strict String decode on artistId threw the
    /// whole album away and left the library empty.
    @Test("Funkwhale: numeric ids on album and songs decode to strings, nothing is dropped")
    func funkwhaleNumericIdsDecode() throws {
        let data = try fixture("funkwhale-album-numeric-ids", ext: "json")
        let env = try JSONDecoder().decode(SubsonicEnvelope.self, from: data)
        let album = try #require(env.subsonicResponse.album)
        #expect(album.id == "2")
        #expect(album.artistId == "1", "the numeric artistId must survive as a string")
        #expect(album.song?.count == 2)
        #expect(album.song?.first?.albumId == "2")
        // Rot-Probe: the strict form (String only) throws on this body.
        struct Strict: Decodable {
            struct R: Decodable { struct A: Decodable { let artistId: String }; let album: A }
            enum CodingKeys: String, CodingKey { case r = "subsonic-response" }
            let r: R
        }
        #expect(throws: (any Error).self) { _ = try JSONDecoder().decode(Strict.self, from: data) }
    }

    // MARK: Podcast subscriptions store (corrupt ≠ missing)

    /// Every broken body stands as the payload of a show row. The start
    /// reads none of them, the next subscription is written beside them, and
    /// each broken row stays as it lay, for a build that can read it.
    @Test("rows of the subscriptions nobody can read stay as they are when the next subscription is written")
    func corruptStorePreserved() async throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let folder = try OwnFolder()
        defer { folder.remove() }
        let connection = try folder.database().connection()
        _ = try await PodcastRowStore(connection: connection)
        for (position, broken) in Broken.allCases.enumerated() {
            let text = String(decoding: try body(broken), as: UTF8.self)
            _ = try await connection.run("INSERT INTO show (id, position, payload) VALUES (?, ?, CAST(? AS BLOB))",
                                         [.text(broken.rawValue), .integer(Int64(position)), .text(text)])
        }

        let subs = PodcastSubscriptions(fileURL: folder.file("podcast_subscriptions.json"), database: folder.database(),
                                        defaults: own.defaults, isTheApp: false)
        subs.serverShowsRead = { true }
        subs.serverShowsWhole = { true }
        await subs.ensureLoaded()
        #expect(subs.shows.isEmpty, "a broken row became a show")
        let feed = try #require(URL(string: "https://feeds.example.org/new.xml"))
        subs._testFeedFetcher = { _ in .show(OwnSubscriptions.show(feed, title: "New")) }
        let subscribed = await subs.subscribe(urlString: feed.absoluteString, notesCloud: false)
        try #require(subscribed)
        await subs.awaitPendingWrites()

        let rows = try await connection.query("SELECT id, CAST(payload AS TEXT) AS body FROM show ORDER BY position, id")
        #expect(rows.count == Broken.allCases.count + 1, "the new show was not written beside the broken rows")
        for broken in Broken.allCases {
            let row = rows.first { $0["id"]?.string == broken.rawValue }
            let lay = String(decoding: try body(broken), as: UTF8.self)
            #expect(row?["body"]?.string == lay, "\(broken.rawValue) was changed or removed")
        }
    }
}
#endif
