// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The AntennaPod decoder on rows with the values measured on the
/// schema fixture (AntennaPod 3.12.0, database version 3110000), and the
/// SQLite reader on that fixture file itself.
struct AntennaPodDatabaseTests {
    private let dlf = AntennaPodDatabase.Feed(id: 1, title: "Das war der Tag",
                                              downloadURL: "https://www.deutschlandfunk.de/das-war-der-tag-102.xml", state: 0)
    private let gone = AntennaPodDatabase.Feed(id: 9, title: "Left", downloadURL: "https://left.example/rss", state: 1)

    private func item(_ id: Int64, feed: Int64 = 1, read: Int64, guid: String? = "guid") -> AntennaPodDatabase.Item {
        AntennaPodDatabase.Item(id: id, feedID: feed, title: "Episode \(id)", identifier: guid,
                                link: "https://www.deutschlandfunk.de/e\(id).html", read: read)
    }

    private func media(_ item: Int64, duration: Int64 = 2_798_000, position: Int64 = 0,
                       lastPlayed: Int64 = 0, completion: Int64 = 0) -> AntennaPodDatabase.Media {
        AntennaPodDatabase.Media(itemID: item, durationMs: duration, positionMs: position,
                                 lastPlayedMs: lastPlayed, completionMs: completion,
                                 downloadURL: "https://podcast-mp3.dradio.de/\(item).mp3?refId=x")
    }

    @Test("started: position and duration from milliseconds, time = last played")
    func started() throws {
        let lib = AntennaPodDatabase.library(
            feeds: [dlf], items: [item(1, read: 0, guid: "7f619668")],
            media: [media(1, position: 930_000, lastPlayed: 1_756_751_400_000, completion: 1_756_751_400_000)])
        #expect(lib.feedURLs == [dlf.downloadURL!])
        let s = try #require(lib.states.first)
        #expect(s.episodeGUID == "7f619668")
        #expect(s.position == 930)
        #expect(s.duration == 2798)
        #expect(s.finished == false)
        #expect(s.stampedAt == 1_756_751_400_000)
        #expect(s.enclosureURL?.hasPrefix("https://podcast-mp3.dradio.de/1.mp3") == true)
        #expect(s.episodeLink == "https://www.deutschlandfunk.de/e1.html")
    }

    @Test("a state names its show by the title of its feed, and none where the feed has none")
    func aStateNamesItsShow() {
        var untitled = dlf
        untitled.title = nil
        for (feed, title) in [(dlf, "Das war der Tag"), (untitled, nil)] as [(AntennaPodDatabase.Feed, String?)] {
            let library = AntennaPodDatabase.library(feeds: [feed], items: [item(1, read: 1)], media: [media(1)])
            #expect(library.states.map(\.showTitle) == [title])
        }
    }

    @Test("played: read=1 with completion time")
    func played() {
        let lib = AntennaPodDatabase.library(
            feeds: [dlf], items: [item(2, read: 1)],
            media: [media(2, duration: 2_802_000, lastPlayed: 1_756_665_600_000, completion: 1_756_665_600_000)])
        #expect(lib.states.count == 1)
        #expect(lib.states.first?.finished == true)
        #expect(lib.states.first?.position == 0)
        #expect(lib.states.first?.stampedAt == 1_756_665_600_000)
    }

    @Test("marked by hand: played without a time, may only fill")
    func markedByHand() {
        let lib = AntennaPodDatabase.library(feeds: [dlf], items: [item(7, read: 1)], media: [media(7)])
        #expect(lib.states.first?.finished == true)
        #expect(lib.states.first?.stampedAt == nil)
    }

    @Test("new and unplayed without a position are no state")
    func unplayedIsNoState() {
        let lib = AntennaPodDatabase.library(
            feeds: [dlf], items: [item(3, read: -1), item(4, read: 0)], media: [media(3), media(4, position: 500)])
        #expect(lib.states.isEmpty)
    }

    @Test("an unsubscribed show stays out with its episodes; without a column, subscribed applies")
    func unsubscribedStaysOut() {
        let lib = AntennaPodDatabase.library(
            feeds: [dlf, gone], items: [item(5, feed: 9, read: 1)], media: [media(5, lastPlayed: 5)])
        #expect(lib.feedURLs == [dlf.downloadURL!])
        #expect(lib.states.isEmpty)
        var old = gone; old.state = nil
        #expect(AntennaPodDatabase.library(feeds: [old], items: [], media: []).feedURLs == [gone.downloadURL!])
    }

    @Test("an entry without a media row: played counts, started cannot be")
    func withoutMedia() {
        let lib = AntennaPodDatabase.library(feeds: [dlf], items: [item(6, read: 1), item(8, read: 0)], media: [])
        #expect(lib.states.map(\.finished) == [true])
        #expect(lib.states.first?.enclosureURL == nil)
    }

    /// The schema fixture built from AntennaPod 3.12.0, read through the
    /// real SQLite path: two feeds, five states out of seven episodes.
    @Test("the schema file reads through the SQLite reader")
    func fixtureFile() throws {
        let data = try CorpusFixture.data("antennapod", ext: "db", subdirectory: "AntennaPod")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("antennapod-\(UUID().uuidString).db")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let lib = try #require(PodcastImport.readAntennaPodDatabase(at: url))
        #expect(lib.feedURLs == ["https://www.deutschlandfunk.de/das-war-der-tag-102.xml",
                                 "https://www1.wdr.de/mediathek/audio/zeitzeichen/zeitzeichen-podcast-100.podcast"])
        #expect(lib.states.count == 5)
        #expect(lib.states.filter(\.finished).count == 3)
        #expect(lib.states.filter { $0.stampedAt == nil }.count == 1)
        let started = lib.states.filter { !$0.finished }
        #expect(started.map(\.position).sorted() == [312, 930])
        #expect(lib.states.allSatisfy { $0.episodeGUID != nil && $0.enclosureURL != nil })
        // Not a database at all: nil, never an empty success.
        let junk = url.deletingLastPathComponent().appendingPathComponent("junk-\(UUID().uuidString).db")
        try Data("not sqlite".utf8).write(to: junk)
        defer { try? FileManager.default.removeItem(at: junk) }
        #expect(PodcastImport.readAntennaPodDatabase(at: junk) == nil)
    }

    /// A database whose second table cannot be read: the episodes lack a
    /// column every AntennaPod export has.
    static func brokenDatabase() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("antennapod-broken-\(UUID().uuidString).db")
        let db = try SQLiteConnection(path: url.path)
        try await db.execute("CREATE TABLE Feeds (id INTEGER, title TEXT, download_url TEXT, state INTEGER)")
        try await db.execute("INSERT INTO Feeds VALUES (1, 'Show', 'https://example.org/feed.xml', 0)")
        try await db.execute("CREATE TABLE FeedItems (id INTEGER, feed INTEGER, link TEXT, read INTEGER)")
        try await db.execute("CREATE TABLE FeedMedia (feeditem INTEGER, duration INTEGER, position INTEGER, download_url TEXT)")
        try await db.execute("PRAGMA journal_mode=DELETE")
        return url
    }

    @Test("a table that cannot be read gives no silent part: the import reads nothing and says why")
    func unreadableTableIsNoPart() async throws {
        let url = try await Self.brokenDatabase()
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(PodcastImport.readAntennaPodDatabase(at: url) == nil, "the feeds came without their episodes")
    }

    /// The files an import reads nothing from, each with the word its line
    /// names the reason by.
    nonisolated enum Unreadable: CaseIterable, Sendable {
        case noFile, noDatabase, noFeeds, noEpisodes, noMedia, feeds, episodes, media, brokenOff

        var reason: String {
            switch self {
            case .noFile: "does not open"
            case .noDatabase, .noFeeds: "no table Feeds"
            case .noEpisodes: "no table FeedItems with feed"
            case .noMedia: "no table FeedMedia with feeditem"
            case .feeds: "table Feeds does not read"
            case .episodes: "table FeedItems does not read"
            case .media: "table FeedMedia does not read"
            case .brokenOff: "table Feeds broke off after"
            }
        }

        @MainActor func file() throws -> URL {
            let items = "CREATE TABLE FeedItems (id INTEGER, feed INTEGER, title TEXT, link TEXT, read INTEGER);"
            let media = "CREATE TABLE FeedMedia (feeditem INTEGER, duration INTEGER, position INTEGER, download_url TEXT);"
            let feeds = "CREATE TABLE Feeds (id INTEGER, title TEXT, download_url TEXT, state INTEGER);"
            let gone = FileManager.default.temporaryDirectory.appendingPathComponent("antennapod-gone-\(UUID().uuidString).db")
            switch self {
            case .noFile: return gone
            case .noDatabase:
                try Data(repeating: 0x61, count: 8_192).write(to: gone)
                return gone
            case .noFeeds: return try AntennaPodNumberTests.file("CREATE TABLE Other (id INTEGER);")
            case .noEpisodes: return try AntennaPodNumberTests.file(feeds + "CREATE TABLE FeedItems (id INTEGER);" + media)
            case .noMedia: return try AntennaPodNumberTests.file(feeds + items)
            case .feeds: return try AntennaPodNumberTests.file("CREATE TABLE Feeds (id INTEGER, download_url TEXT);" + items + media)
            case .episodes:
                return try AntennaPodNumberTests.file(feeds + "CREATE TABLE FeedItems (id INTEGER, feed INTEGER, link TEXT, read INTEGER);" + media)
            case .media:
                return try AntennaPodNumberTests.file(feeds + items + "CREATE TABLE FeedMedia (feeditem INTEGER, position INTEGER, download_url TEXT);")
            case .brokenOff:
                // The feeds fill the last pages of the file; the last one is
                // wiped, so the read begins and cannot end.
                let url = try AntennaPodNumberTests.file(items + media + feeds + """
                    WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 2000)
                    INSERT INTO Feeds SELECT i, 'Show ' || i, 'https://example.org/a-long-enough-address/' || i, 0 FROM n;
                    """)
                var bytes = try Data(contentsOf: url)
                bytes.replaceSubrange((bytes.count - 4_096)..., with: Data(count: 4_096))
                try bytes.write(to: url)
                return url
            }
        }
    }

    @Test("every file the import reads nothing from gives no library and one line that names the reason", arguments: Unreadable.allCases)
    func everyFailureSays(_ kind: Unreadable) throws {
        let url = try kind.file()
        defer { try? FileManager.default.removeItem(at: url) }
        var said: [String] = []
        #expect(PodcastImport.readAntennaPodDatabase(at: url, say: { said.append($0) }) == nil)
        #expect(said.count == 1 && said.first?.hasPrefix("ANTENNAPOD import: ") == true
                && said.first?.contains(kind.reason) == true, "\(kind): \(said)")
    }

    /// The files the Apple Podcasts import reads nothing from, each with the
    /// word its line names the reason by.
    @Test("a file that is no Apple Podcasts database gives no library and one line that names the reason", .timeLimit(.minutes(1)))
    func anUnreadableAppleFileSays() throws {
        let noDatabase = FileManager.default.temporaryDirectory.appendingPathComponent("apple-junk-\(UUID().uuidString).sqlite")
        try Data(repeating: 0x61, count: 8_192).write(to: noDatabase)
        let gone = noDatabase.appendingPathExtension("gone")
        let other = try AntennaPodNumberTests.file("CREATE TABLE Other (id INTEGER);")
        let broken = try AntennaPodNumberTests.file("""
            CREATE TABLE ZMTPODCAST (Z_PK INTEGER, ZFEEDURL TEXT, ZSUBSCRIBED INTEGER);
            WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 2000)
            INSERT INTO ZMTPODCAST SELECT i, 'https://example.org/a-long-enough-address/' || i, 1 FROM n;
            """)
        var bytes = try Data(contentsOf: broken)
        bytes.replaceSubrange((bytes.count - 4_096)..., with: Data(count: 4_096))
        try bytes.write(to: broken)
        defer { for url in [noDatabase, other, broken] { try? FileManager.default.removeItem(at: url) } }
        for (url, reason) in [(gone, "does not open"), (noDatabase, "neither shows"), (other, "neither shows"), (broken, "broke off after")] {
            var said: [String] = []
            let library = PodcastImport.readAppleLibrary(at: url, say: { said.append($0) })
            #expect(library == nil, "\(reason): an unreadable file reads as an empty library")
            #expect(said.count == 1 && said.first?.hasPrefix("APPLE import: ") == true && said.first?.contains(reason) == true, "\(said)")
        }
    }
}
#endif
