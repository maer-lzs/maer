// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SQLite3
@testable import Maer

/// An AntennaPod file is a database the person brings along. A number in it
/// that is no finite number, or does not fit, made the reader stop the
/// whole app: text went through `Double` into `Int64`, and `Int64` traps on
/// "nan" and on 1e30. Such a field now counts as absent, like an empty one.
struct AntennaPodNumberTests {
    @Test("the rule: whole numbers and decimals read, anything not finite or out of range reads as absent")
    func theRule() {
        #expect(AntennaPodDatabase.integer("12") == 12)
        #expect(AntennaPodDatabase.integer("12.9") == 12)
        #expect(AntennaPodDatabase.integer("-3") == -3)
        for broken in ["nan", "inf", "-inf", "1e30", "-1e30", "abc", ""] {
            #expect(AntennaPodDatabase.integer(broken) == 0, "\(broken)")
        }
        #expect(AntennaPodDatabase.integer(nil) == 0)
    }

    static func file(_ sql: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("antennapod-numbers-\(UUID().uuidString).db")
        var db: OpaquePointer?
        try #require(sqlite3_open(url.path, &db) == SQLITE_OK)
        try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        return url
    }

    @Test("a file with nan and 1e30 in its media reads without stopping the app, and the sound rows read as before")
    func aBrokenNumberReadsAsAbsent() throws {
        let url = try Self.file("""
            CREATE TABLE Feeds (id INTEGER, title TEXT, download_url TEXT, state INTEGER);
            CREATE TABLE FeedItems (id INTEGER, feed INTEGER, title TEXT, item_identifier TEXT, link TEXT, read INTEGER);
            CREATE TABLE FeedMedia (feeditem INTEGER, duration TEXT, position TEXT, last_played_time TEXT,
                                    playback_completion_date TEXT, download_url TEXT);
            INSERT INTO Feeds VALUES (5, 'Show', 'https://numbers.example/feed', 0);
            INSERT INTO FeedItems VALUES (7, 5, 'Broken', 'guid-broken', NULL, 0);
            INSERT INTO FeedItems VALUES (8, 5, 'Sound', 'guid-sound', NULL, 0);
            INSERT INTO FeedMedia VALUES (7, '1e30', 'nan', 'inf', '0', 'https://numbers.example/broken.mp3');
            INSERT INTO FeedMedia VALUES (8, '3600000', '60000', '1700000000000', '0', 'https://numbers.example/sound.mp3');
            """)
        defer { try? FileManager.default.removeItem(at: url) }
        let library = try #require(PodcastImport.readAntennaPodDatabase(at: url))
        #expect(library.feedURLs == ["https://numbers.example/feed"])
        let sound = library.states.first { $0.episodeGUID == "guid-sound" }
        #expect(sound?.position == 60, "the sound row did not read as before")
        #expect(!library.states.contains { $0.episodeGUID == "guid-broken" && $0.position != 0 },
                "a position of nan became a stand")
    }

    @Test("a number the device cannot count stops the app in no column of the file, and the sound column beside it reads",
          arguments: ["nan", "inf", "1e30"])
    func onlyTheRuleConverts(_ broken: String) throws {
        let url = try Self.file("""
            CREATE TABLE Feeds (id TEXT, title TEXT, download_url TEXT, state TEXT);
            CREATE TABLE FeedItems (id TEXT, feed TEXT, title TEXT, item_identifier TEXT, link TEXT, read TEXT);
            CREATE TABLE FeedMedia (feeditem TEXT, duration TEXT, position TEXT, last_played_time TEXT,
                                    playback_completion_date TEXT, download_url TEXT);
            INSERT INTO Feeds VALUES ('\(broken)', 'Show', 'https://numbers.example/feed', '\(broken)');
            INSERT INTO FeedItems VALUES ('\(broken)', '\(broken)', 'Episode', 'guid', NULL, '\(broken)');
            INSERT INTO FeedMedia VALUES ('\(broken)', '\(broken)', '60000', '\(broken)', '\(broken)', 'https://numbers.example/e.mp3');
            """)
        defer { try? FileManager.default.removeItem(at: url) }
        let library = try #require(PodcastImport.readAntennaPodDatabase(at: url))
        #expect(library.feedURLs == ["https://numbers.example/feed"])
        let state = try #require(library.states.first)
        #expect(library.states.count == 1 && state.position == 60 && !state.finished)
        #expect(state.duration == nil && state.stampedAt == nil, "\(broken) became a value")
    }
}
#endif
