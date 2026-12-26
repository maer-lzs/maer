// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The played history from the device (Build 47): older entries without title
/// and show, three entries „vor 56 Jahren“. A title that was missing when
/// writing is filled in later, without new listening; no date before 2000.
@MainActor
struct ListenHistoryHealTests {
    private let real = 1_753_180_608_000.0

    @Test("A point in time in seconds becomes milliseconds, a duration takes the point in time of the listening state, a real one stays")
    func theDatesHeal() {
        #expect(PodcastListenLog.healedPlayedAt(current: 1_753_180_608, stored: nil) == real,
                "a moment in seconds is the same moment in milliseconds")
        #expect(PodcastListenLog.healedPlayedAt(current: 3600, stored: [3600, real, 3600]) == real)
        #expect(PodcastListenLog.healedPlayedAt(current: 50_000_000, stored: [10, real]) == real,
                "a value that is neither seconds nor a date takes the stand's moment")
        #expect(PodcastListenLog.healedPlayedAt(current: 50_000_000, stored: nil) == nil)
        #expect(PodcastListenLog.healedPlayedAt(current: real, stored: nil) == nil, "a true moment stays")
        #expect(PodcastListenLog.healedPlayedAt(current: 3600, stored: [10, 99]) == nil,
                "a stand whose own moment is no date is not copied")
    }

    @Test("No date before 2000 is shown")
    func noDateBefore2000IsShown() {
        func entry(_ at: Double) -> PodcastListenLog.Entry {
            .init(guid: "g", episodeTitle: "E", showTitle: "S", feedURL: "", duration: 60,
                  playedAt: at, unplayedAt: nil, synthesizedAt: false)
        }
        #expect(PodcastListenLog.shownDate(entry(3600)) == nil)
        #expect(PodcastListenLog.shownDate(entry(1_753_180_608)) == nil, "seconds read as milliseconds is 1970")
        #expect(PodcastListenLog.shownDate(entry(real)) == Date(timeIntervalSince1970: real / 1000))
    }

    @Test("A title that was missing when writing arrives with the next note of the same state, without new listening")
    func aMissingTitleArrivesWithoutANewListen() {
        let log = PodcastListenLog(database: OwnDatabase.make(), identity: { nil })
        let guid = "rss:heal:\(UUID().uuidString)"
        // The reconcile wrote it while the episode was not in the stock.
        log.noteIfPlayed(guid: guid, duration: 600, episodeTitle: "", showTitle: "", feedURL: "",
                         written: [600, real])
        #expect(log.entries[guid]?.episodeTitle == "", "the entry stands without a title, else the case measures nothing")
        // The same stand again, now with the episode known: not newer.
        log.noteIfPlayed(guid: guid, duration: 600, episodeTitle: "Folge", showTitle: "Sendung",
                         feedURL: "https://feed.example/x", written: [600, real])
        #expect(log.entries[guid]?.episodeTitle == "Folge")
        #expect(log.entries[guid]?.showTitle == "Sendung")
        #expect(log.entries[guid]?.playedAt == real, "the moment did not move: no new listen was booked")
    }

    @Test("the first to ask for the entries reads them from the rows: an unread log is not an empty one")
    func theFirstReaderReadsTheRows() async {
        let database = OwnDatabase.make()
        let guid = "rss:read:\(UUID().uuidString)"
        let writer = PodcastListenLog(database: database, identity: { nil })
        writer.noteIfPlayed(guid: guid, duration: 600, episodeTitle: "Folge", showTitle: "Sendung", feedURL: "", written: [600, real])
        await writer.awaitPendingWrites()
        #expect(PodcastListenLog(database: database, identity: { nil }).entries[guid]?.showTitle == "Sendung")
    }

    @Test("a sync that brings many heard episodes at once writes the log once", .ownStores)
    func aSyncWritesOnce() {
        let log = PodcastListenLog(database: OwnDatabase.make(), identity: { nil })
        let guids = (1...5).map { "rss:sync:\(UUID().uuidString)-\($0)" }
        for guid in guids { ListeningStore.store(guid, entry: [600, real, 600], epoch: nil) }
        log.noteReconciled(guids: guids, before: [:])
        #expect(Set(log.entries.keys) == Set(guids), "the precondition: every episode is in the log")
        #expect(log.rowWrites == 1)
        log.noteReconciled(guids: guids, before: [:])
        #expect(log.rowWrites == 1, "a sync without news writes")
    }

    @Test("The history fills in on reading what is resolvable today; what is not resolvable stays empty and is named")
    func theHistoryFillsWhatResolves() throws {
        let log = PodcastListenLog(database: OwnDatabase.make(), identity: { nil })
        let known = "rss:heal:\(UUID().uuidString)"
        let gone = "rss:heal:\(UUID().uuidString)"
        for guid in [known, gone] {
            log.noteIfPlayed(guid: guid, duration: 600, episodeTitle: "", showTitle: "", feedURL: "",
                             written: [600, real])
        }
        let rows = log.history { guid in guid == known ? ("Folge", "Sendung", "https://feed.example/x") : nil }
        #expect(rows.first { $0.guid == known }?.episodeTitle == "Folge")
        #expect(rows.first { $0.guid == known }?.showTitle == "Sendung")
        #expect(rows.first { $0.guid == gone }?.episodeTitle == "", "nothing is invented for what does not resolve")
    }

    @Test("The row shows a name for a missing title and the title where there is one")
    func theRowNamesWhatIsMissing() {
        #expect(HistoryRow.shownTitle("") == String(localized: "Title unknown"))
        #expect(HistoryRow.shownTitle("Folge") == "Folge")
    }

    /// The second line is one text: who, then how long ago. At a large size
    /// it wraps as one line instead of two columns side by side.
    @Test("the second line is one text: who, then how long ago; if one is missing, the other stands alone")
    func theSecondLineIsOneText() {
        #expect(HistoryRow.secondLine(subtitle: "Seed Artist", when: "11 minutes ago") == "Seed Artist · 11 minutes ago")
        #expect(HistoryRow.secondLine(subtitle: "", when: "last month") == "last month")
        #expect(HistoryRow.secondLine(subtitle: "Ada Author", when: nil) == "Ada Author")
        #expect(HistoryRow.secondLine(subtitle: "", when: nil) == "")
    }
}
#endif
