// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import SQLite3   // foreign databases (Apple Podcasts, AntennaPod), opened immutable over a URI; the app's own file has its reader in Storage

/// Import of podcast subscriptions (and, from Apple Podcasts, also
/// progress/played) from external sources. Two paths:
///
/// 1. **OPML**. The open standard that (almost) every podcast app exports.
///    Holds only the feed URLs, no progress.
/// 2. **Apple Podcasts**. Apple offers no export and no API. The only way to
///    subscriptions + progress + played is the private Core Data database
///    `MTLibrary.sqlite` from the Mac (~/Library/Group Containers/…/Documents).
///    Read here read-only + defensively against schema changes; if an Apple
///    version breaks the schema, the import just returns what it finds.
enum PodcastImport {

    // MARK: - OPML

    /// All `xmlUrl` feeds from an OPML file (order as in the file).
    /// `nil` when the XML is not well-formed: a partial
    /// list from a broken file must fail visibly, not import silently.
    nonisolated static func parseOPML(_ data: Data) -> [String]? {
        // The one OPML reader lives in the core layer; a plain list is its
        // extended form without episode outlines.
        OvercastOPML.parse(data)?.feedURLs
    }

    // MARK: - Apple Podcasts (MTLibrary.sqlite)

    /// Apple stores dates on the Core-Data epoch (seconds since 2001-01-01).
    /// Converted defensively: a value that does not land in the plausible
    /// window is discarded rather than guessed at.
    nonisolated static func appleTimestampMs(_ raw: Double?) -> Double? {
        guard let raw, raw > 0 else { return nil }
        let unixSeconds = raw + 978_307_200
        // Podcasts app exists since 2012; a moment before that or in the
        // far future is not a playback date.
        guard unixSeconds > 1_325_376_000, unixSeconds < 4_102_444_800 else { return nil }
        return unixSeconds * 1000
    }

    /// One Apple Podcasts show as far as import selection cares.
    nonisolated struct AppleShow: Sendable, Equatable {
        let feedURL: String?
        let isSubscribed: Bool
    }

    /// Pure import selection (testable): only ACTIVE (subscribed/followed)
    /// shows are taken; a subscribed show WITHOUT a public feed URL is a
    /// paid/exclusive one that can't be imported and is counted for a hint.
    /// Unsubscribed historical shows are ignored entirely.
    nonisolated static func selectImportable(_ shows: [AppleShow]) -> (feeds: [String], paidUnimportable: Int) {
        var feeds: [String] = []
        var paid = 0
        for show in shows where show.isSubscribed {
            if let feed = show.feedURL, !feed.isEmpty { feeds.append(feed) } else { paid += 1 }
        }
        return (feeds, paid)
    }

    /// Reads one foreign source into the common library. nil when the
    /// file cannot be read as that source; the caller shows the reason.
    /// The SQLite read runs off the main actor, it can take a while for a
    /// large database; the caller's security-scoped access applies
    /// process-wide.
    nonisolated static func readLibrary(source: ForeignSource, at url: URL) async -> ForeignLibrary? {
        switch source {
        case .opml:
            do {
                return OvercastOPML.parse(try Data(contentsOf: url))
            } catch {
                Logger.rss.error("OPML import: file unreadable: \(FailureReason.of(error), privacy: .public)")
                return nil
            }
        case .applePodcasts:
            // detached because the parse is CPU work off the MainActor
            return await Task.detached(priority: .userInitiated) {
                readAppleLibrary(at: url)
            }.value
        case .antennaPod:
            // detached because the parse is CPU work off the MainActor
            return await Task.detached(priority: .userInitiated) {
                readAntennaPodDatabase(at: url)
            }.value
        case .pocketCasts:
            // Not a file; the client reads the account behind the sign-in.
            return nil
        }
    }

    // MARK: - AntennaPod (database export)

    /// Reads AntennaPod's exported database read-only and hands the three
    /// tables to the pure decoder. nil when the file is no SQLite database
    /// or lacks one of the tables or the column that joins them; a missing
    /// optional column reads as absent rather than aborting. Every way out without a library says why to `say`.
    nonisolated static func readAntennaPodDatabase(
        at url: URL, say: (String) -> Void = { Logger.rss.error("\($0, privacy: .public)") }) -> ForeignLibrary? {
        var db: OpaquePointer?
        let uri = url.absoluteString + "?immutable=1"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK, let db else {
            let code = db.map { sqlite3_errcode($0) } ?? -1
            if let db { sqlite3_close(db) }
            say("ANTENNAPOD import: the file does not open as a database, code \(code)")
            return nil
        }
        defer { sqlite3_close(db) }
        let feedCols = columns(db, table: "Feeds")
        guard feedCols.contains("download_url") else {
            say("ANTENNAPOD import: no table Feeds with download_url, not an AntennaPod export")
            return nil
        }
        let itemCols = columns(db, table: "FeedItems")
        let mediaCols = columns(db, table: "FeedMedia")
        for (table, column, cols) in [("FeedItems", "feed", itemCols), ("FeedMedia", "feeditem", mediaCols)]
        where !cols.contains(column) {
            say("ANTENNAPOD import: no table \(table) with \(column), the states cannot be read")
            return nil
        }

        func int(_ s: String?) -> Int64 { AntennaPodDatabase.integer(s) }
        var feeds: [AntennaPodDatabase.Feed] = []
        let stateSelect = feedCols.contains("state") ? "state" : "NULL"
        guard let feedRows = readAll(db, "SELECT id, title, download_url, \(stateSelect) FROM Feeds", table: "Feeds", say: say) else {
            return nil
        }
        for row in feedRows {
            feeds.append(.init(id: int(row[0]), title: row[1], downloadURL: row[2],
                               state: row[3].flatMap(Int64.init)))
        }
        var items: [AntennaPodDatabase.Item] = []
        let identifier = itemCols.contains("item_identifier") ? "item_identifier" : "NULL"
        guard let itemRows = readAll(db, "SELECT id, feed, title, \(identifier), link, read FROM FeedItems", table: "FeedItems", say: say) else {
            return nil
        }
        for row in itemRows {
            items.append(.init(id: int(row[0]), feedID: int(row[1]), title: row[2],
                               identifier: row[3], link: row[4], read: int(row[5])))
        }
        var media: [AntennaPodDatabase.Media] = []
        let lastPlayed = mediaCols.contains("last_played_time") ? "last_played_time" : "0"
        let completion = mediaCols.contains("playback_completion_date") ? "playback_completion_date" : "0"
        guard let mediaRows = readAll(db, "SELECT feeditem, duration, position, \(lastPlayed), \(completion), download_url FROM FeedMedia", table: "FeedMedia", say: say) else {
            return nil
        }
        for row in mediaRows {
            media.append(.init(itemID: int(row[0]), durationMs: int(row[1]), positionMs: int(row[2]),
                               lastPlayedMs: int(row[3]), completionMs: int(row[4]), downloadURL: row[5]))
        }
        return AntennaPodDatabase.library(feeds: feeds, items: items, media: media)
    }

    /// Reads the Apple Podcasts database read-only. `nil`, with the reason
    /// said, when the file is no database, holds neither shows nor episodes
    /// in a form known here, or a table breaks off. Other missing columns do
    /// NOT abort. Just less is returned (personal/best-effort, see the type
    /// doc). Each episode names its show by row number
    /// (`ZMTEPISODE.ZPODCAST` to `ZMTPODCAST.Z_PK`), so a state carries its
    /// show's feed and lands the moment that show is followed; a row without
    /// a show, or a schema without the column, leaves the feed nil and the
    /// ladder searches every show at the end.
    nonisolated static func readAppleLibrary(
        at url: URL, say: (String) -> Void = { Logger.rss.error("\($0, privacy: .public)") }) -> ForeignLibrary? {
        var db: OpaquePointer?
        // `immutable=1`: the copied file does not change → SQLite reads without
        // locks/WAL side files (usually missing after copying) and never writes
        // to the foreign file. URI from the file:// absoluteString so special
        // characters in the path are encoded correctly.
        let uri = url.absoluteString + "?immutable=1"
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
        guard sqlite3_open_v2(uri, &db, flags, nil) == SQLITE_OK, let db else {
            let code = db.map { sqlite3_errcode($0) } ?? -1
            if let db { sqlite3_close(db) }
            say("APPLE import: the file does not open as a database, code \(code)")
            return nil
        }
        defer { sqlite3_close(db) }

        let podcastCols = columns(db, table: "ZMTPODCAST")
        let episodeCols = columns(db, table: "ZMTEPISODE")
        let enclosureCol = firstPresent(["ZENCLOSUREURL", "ZASSETURL", "ZWEBPAGEURL"], in: episodeCols)
        guard podcastCols.contains("ZFEEDURL") || enclosureCol != nil else {
            say("APPLE import: neither shows with a feed nor episodes with an address, not an Apple Podcasts database")
            return nil
        }

        // Feeds: only ACTIVE (subscribed/followed) shows. Not the whole
        // historical list. A subscribed show without a public feed URL is a
        // paid/Apple-exclusive one: counted for a hint, not imported. Older
        // schemas without a follow flag fall back to taking every show with a
        // feed URL (the paid count is then unreliable → suppressed).
        var feedURLs: [String] = []
        var feedTitles: [String: String] = [:]
        var paidCount = 0
        // Every show of the file, followed or not: a file that follows none
        // says so on the sheet instead of a bare 0.
        var showsInFile: Int?
        if podcastCols.contains("ZFEEDURL") {
            let subCol = firstPresent(
                ["ZSUBSCRIBED", "ZISSUBSCRIBED", "ZFOLLOWING", "ZISFOLLOWED", "ZFOLLOWED"],
                in: podcastCols)
            // The title comes last, so the column positions above stay as they were.
            let titleCol = firstPresent(["ZTITLE"], in: podcastCols)
            let selectCols = ([ "ZFEEDURL"] + [subCol, titleCol].compactMap { $0 }).joined(separator: ", ")
            var shows: [AppleShow] = []
            guard let rows = readAll(db, "SELECT \(selectCols) FROM ZMTPODCAST", source: "APPLE", table: "ZMTPODCAST", say: say) else {
                return nil
            }
            for row in rows {
                // No follow column (old schema) → treat all as subscribed (prior behaviour).
                let subscribed = subCol == nil ? true : (Double(row[1] ?? "") ?? 0) > 0
                shows.append(AppleShow(feedURL: row[0], isSubscribed: subscribed))
                if titleCol != nil, let url = row[0], let title = row.last ?? nil, !title.isEmpty {
                    feedTitles[url] = title
                }
            }
            showsInFile = shows.count
            let selected = selectImportable(shows)
            feedURLs = selected.feeds
            paidCount = subCol != nil ? selected.paidUnimportable : 0
        }

        // Every show by its row number, followed or not: a state of a show
        // no longer followed still names it, and the ladder settles a
        // shared handle by the show.
        var showByRow: [String: (feed: String, title: String?)] = [:]
        if podcastCols.contains("Z_PK"), podcastCols.contains("ZFEEDURL") {
            let title = podcastCols.contains("ZTITLE") ? "ZTITLE" : "NULL"
            guard let rows = readAll(db, "SELECT Z_PK, ZFEEDURL, \(title) FROM ZMTPODCAST", source: "APPLE", table: "ZMTPODCAST", say: say) else {
                return nil
            }
            for row in rows {
                guard let pk = row[0], let feed = row[1], !feed.isEmpty else { continue }
                showByRow[pk] = (feed, row[2].flatMap { $0.isEmpty ? nil : $0 })
            }
        }

        // Progress/played per episode via the enclosure URL.
        var states: [ForeignListeningState] = []
        if let urlCol = enclosureCol {
            let playheadCol = firstPresent(["ZPLAYHEAD", "ZLASTPLAYHEADPOSITION", "ZPROGRESS"], in: episodeCols)
            let durationCol = firstPresent(["ZDURATION", "ZASSETDURATION"], in: episodeCols)
            let playedCol = firstPresent(["ZPLAYSTATE", "ZISPLAYED", "ZPLAYED"], in: episodeCols)
            // The play COUNT is the second witness, and the decisive one:
            // cross-tabulated on a real store, every hand-marked episode had
            // state 2 and count 0, every listened-through one state 0 and
            // count 1. Apple resets state and playhead on completion. The
            // state alone missed 1,163 finished episodes.
            let playCountCol = firstPresent(["ZPLAYCOUNT", "ZPLAYEDCOUNT", "ZTIMESPLAYED"], in: episodeCols)
            // Measured on the real store: ZPLAYSTATELASTMODIFIEDDATE is
            // filled for BOTH played classes (hand-marked and listened
            // through), ZLASTDATEPLAYED only for the listened-through ones.
            // So both columns are read PER ROW: the playback date where it
            // exists, the state-change date otherwise. Practically nothing
            // falls back to the import moment.
            let playedDateCol = firstPresent(["ZLASTDATEPLAYED"], in: episodeCols)
            let stateDateCol = firstPresent(["ZPLAYSTATELASTMODIFIEDDATE"], in: episodeCols)
            let titleCol = firstPresent(["ZTITLE", "ZCLEANEDTITLE"], in: episodeCols)
            let showCol = showByRow.isEmpty ? nil : firstPresent(["ZPODCAST"], in: episodeCols)

            var selected = [urlCol]
            if let playheadCol { selected.append(playheadCol) }
            if let durationCol { selected.append(durationCol) }
            if let playedCol { selected.append(playedCol) }
            if let playCountCol { selected.append(playCountCol) }
            if let playedDateCol { selected.append(playedDateCol) }
            if let stateDateCol { selected.append(stateDateCol) }
            if let titleCol { selected.append(titleCol) }
            if let showCol { selected.append(showCol) }

            let sql = "SELECT \(selected.joined(separator: ", ")) FROM ZMTEPISODE WHERE \(urlCol) IS NOT NULL"
            guard let rows = readAll(db, sql, source: "APPLE", table: "ZMTEPISODE", say: say) else { return nil }
            for row in rows {
                guard let enclosure = row[0], !enclosure.isEmpty else { continue }
                var idx = 1
                func next(_ col: String?) -> String? {
                    guard col != nil else { return nil }
                    defer { idx += 1 }
                    return idx < row.count ? row[idx] : nil
                }
                let playhead = next(playheadCol).flatMap(Double.init) ?? 0
                let duration = next(durationCol).flatMap(Double.init) ?? 0
                let stateRaw = next(playedCol).flatMap(Double.init) ?? 0
                let playCount = next(playCountCol).flatMap(Double.init) ?? 0
                let playedDate = appleTimestampMs(next(playedDateCol).flatMap(Double.init))
                let stateDate = appleTimestampMs(next(stateDateCol).flatMap(Double.init))
                let timestamp = playedDate ?? stateDate
                let title = next(titleCol)
                let show = next(showCol).flatMap { showByRow[$0] }
                // Apple: ZPLAYSTATE == 2 is "marked played". OR the episode
                // was actually listened through, which only the count knows.
                let stateSaysPlayed = (playedCol == "ZPLAYSTATE") ? stateRaw >= 2 : stateRaw > 0
                let isPlayed = stateSaysPlayed || playCount > 0
                if playhead > 1 || isPlayed {
                    states.append(ForeignListeningState(
                        feedURL: show?.feed, showTitle: show?.title,
                        episodeGUID: nil, enclosureURL: enclosure,
                        episodeLink: nil, episodeTitle: title,
                        position: playhead, duration: UsableDuration.of(duration),
                        finished: isPlayed, stampedAt: timestamp))
                }
            }
        }

        return ForeignLibrary(feedURLs: feedURLs, states: states,
                              feedTitles: feedTitles.filter { feedURLs.contains($0.key) },
                              unimportablePaidCount: paidCount, showsInSource: showsInFile)
    }

    // MARK: - SQLite helpers (defensive, no third-party dependency)

    /// Column names of a table (empty if the table is missing).
    private nonisolated static func columns(_ db: OpaquePointer, table: String) -> Set<String> {
        var cols: Set<String> = []
        // An unreadable file names no column, and its reader says so.
        for row in readAll(db, "PRAGMA table_info(\(table))", source: "", table: table, say: { _ in }) ?? [] {
            if let name = row[1] { cols.insert(name) }  // name = second column
        }
        return cols
    }

    private nonisolated static func firstPresent(_ candidates: [String], in cols: Set<String>) -> String? {
        candidates.first { cols.contains($0) }
    }

    /// Every row of a SELECT, or nil with a log line when the table cannot be
    /// read whole (it does not prepare, or a step fails before the end): the
    /// import takes a whole database or none, never a silent part.
    private nonisolated static func readAll(_ db: OpaquePointer, _ sql: String, source: String = "ANTENNAPOD", table: String,
                                            say: (String) -> Void) -> [[String?]]? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            say("\(source) import: table \(table) does not read, code \(sqlite3_errcode(db))")
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        var rows: [[String?]] = []
        var step = sqlite3_step(stmt)
        while step == SQLITE_ROW {
            rows.append((0..<sqlite3_column_count(stmt)).map { i in
                sqlite3_column_text(stmt, i).map { String(cString: $0) }
            })
            step = sqlite3_step(stmt)
        }
        guard step == SQLITE_DONE else {
            say("\(source) import: table \(table) broke off after \(rows.count) rows, code \(step)")
            return nil
        }
        return rows
    }
}
