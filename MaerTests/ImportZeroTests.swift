// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SQLite3
@testable import Maer

/// A file whose shows are all unfollowed read like an empty one: the
/// preview and the result said 0 and nothing more, and the listening
/// states waited for a follow nobody saw coming. The reader counts every
/// show of the source, and the sheet says why nothing was subscribed.
struct ImportZeroTests {
    static func appleFile(followed: [Bool]) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("apple-zero-\(UUID().uuidString).sqlite")
        var db: OpaquePointer?
        try #require(sqlite3_open(file.path, &db) == SQLITE_OK)
        var sql = """
        CREATE TABLE ZMTPODCAST (ZFEEDURL TEXT, ZSUBSCRIBED INTEGER, ZTITLE TEXT);
        CREATE TABLE ZMTEPISODE (ZENCLOSUREURL TEXT);

        """
        for (index, on) in followed.enumerated() {
            sql += "INSERT INTO ZMTPODCAST VALUES ('https://zero.example/\(index)', \(on ? 1 : 0), 'Show \(index)');\n"
        }
        try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        return file
    }

    @Test("the Apple reader counts every show of the file, followed or not")
    func theAppleReaderCountsEveryShow() throws {
        let none = try Self.appleFile(followed: [false, false, false])
        defer { try? FileManager.default.removeItem(at: none) }
        let unfollowed = try #require(PodcastImport.readAppleLibrary(at: none))
        #expect(unfollowed.feedURLs.isEmpty)
        #expect(unfollowed.showsInSource == 3)
        let one = try Self.appleFile(followed: [false, true, false])
        defer { try? FileManager.default.removeItem(at: one) }
        let followed = try #require(PodcastImport.readAppleLibrary(at: one))
        #expect(followed.feedURLs.count == 1)
        #expect(followed.showsInSource == 3)
    }

    @Test("the rule: shows in the source and none followed says how many, else nothing")
    func theRule() {
        #expect(ForeignImportPreview.namesNoFollowedShow(feeds: 0, inSource: 3) == 3)
        #expect(ForeignImportPreview.namesNoFollowedShow(feeds: 1, inSource: 3) == nil)
        #expect(ForeignImportPreview.namesNoFollowedShow(feeds: 0, inSource: nil) == nil, "a source that names only followed shows")
        #expect(ForeignImportPreview.namesNoFollowedShow(feeds: 0, inSource: 0) == nil, "an empty file says nothing of this")
    }

    @Test("the preview and the result ask the rule and say the sentence, in every language of the catalogue", .needsTheSources)
    func theSheetSaysWhy() throws {
        let sheet = try FetchAnswerTests.squeezedSource("Sources/Views/Podcasts/ForeignImportSheet.swift")
        // One component says it in both places: the rule, the sentence and
        // its identifier stand once, the component is used twice.
        #expect(sheet.components(separatedBy: "ForeignImportPreview.namesNoFollowedShow(").count - 1 == 1)
        #expect(sheet.components(separatedBy: "Text(\"The file names").count - 1 == 1)
        #expect(sheet.components(separatedBy: "\"foreign-import-none-followed\"").count - 1 == 1)
        #expect(sheet.components(separatedBy: "NoneFollowedLine(feeds:").count - 1 == 2)
        let key = "The file names %lld shows, but none of them is followed there. Nothing was subscribed; listening progress is applied once you follow a show."
        let data = try Data(contentsOf: SourceTree.root.appendingPathComponent("Sources/Localizable.xcstrings"))
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])
        let entry = try #require(strings[key] as? [String: Any], "the sentence is not in the catalogue")
        let languages = Set((entry["localizations"] as? [String: Any] ?? [:]).keys)
        #expect(languages.isSuperset(of: ["de", "es", "fr", "it"]))
    }
}
#endif
