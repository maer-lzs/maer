// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
@testable import Maer

/// Between the person's tail and the true end a title SHOWS as played, and
/// its played or finished toggle offers "played" there: it writes the end and
/// moves on. Only at the true end (or a server's finished flag) does the
/// toggle offer "unplayed". A toggle that read what the row shows offered
/// "unplayed" in the last minute and wrote 0 over it.
@MainActor
@Suite(.ownStores)
struct MarkGestureAtTrueEndTests {
    private static let duration: Double = 3_600
    private static let tail: Double = 60

    private static func episode(_ id: String) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(
            metadata: LibraryItemMetadata(title: "Folge", authorName: nil, narratorName: nil, seriesName: nil,
                                          genres: nil, publishedYear: nil, description: nil),
            duration: duration, chapters: nil, tracks: nil), addedAt: nil)
    }

    private static var now: Double { Date().timeIntervalSince1970 * 1000 }

    // MARK: - The rule

    @Test("the rule: true end offers unplayed, otherwise played")
    func theRule() {
        #expect(ProgressMark.markGesture(atTrueEnd: true) == .markUnplayed)
        #expect(ProgressMark.markGesture(atTrueEnd: false) == .markPlayed)
        #expect(ProgressMark.MarkGesture.markPlayed.marksPlayed)
        #expect(!ProgressMark.MarkGesture.markUnplayed.marksPlayed)
    }

    // MARK: - Episodes (device mark)

    private static func episodeGesture(entry: [Double]?) -> ProgressMark.MarkGesture {
        let id = "rss:mark-gesture:\(UUID().uuidString)"
        if let entry { ListeningStore.store(id, entry: entry) }
        return podcastMarkGesture(Self.episode(id))
    }

    @Test("episode before the threshold (half played): mark played")
    func episodeBeforeTheTail() {
        #expect(Self.episodeGesture(entry: [1_800, Self.now, Self.duration]) == .markPlayed)
    }

    @Test("episode within the threshold (59:00 of 60:00, threshold 60 s): mark played")
    func episodeWithinTheTail() {
        let entry = [3_540, Self.now, Self.duration]
        // The precondition, assured: the row SHOWS this episode as played.
        #expect(ProgressMark.state(stored: entry, currentDuration: Self.duration, tail: Self.tail) == .played,
                "the row must show the episode as played")
        #expect(Self.episodeGesture(entry: entry) == .markPlayed,
                "within the tail the toggle offers unplayed and writes 0")
    }

    @Test("episode at the true end and with a mark without duration: mark unplayed")
    func episodeAtTheTrueEnd() {
        #expect(Self.episodeGesture(entry: [Self.duration, Self.now, Self.duration]) == .markUnplayed)
        #expect(Self.episodeGesture(entry: [ProgressMark.playedSentinel, Self.now]) == .markUnplayed)
    }

    @Test("episode untouched: mark played")
    func episodeUntouched() {
        #expect(Self.episodeGesture(entry: nil) == .markPlayed)
    }

    @Test("episode within the threshold: the question writes nothing")
    func askingWritesNothing() {
        let id = "rss:mark-gesture-read:\(UUID().uuidString)"
        let entry = [3_540, Self.now, Self.duration]
        ListeningStore.store(id, entry: entry)
        _ = podcastMarkGesture(Self.episode(id))
        #expect(ListeningStore.backup(id) == entry, "asking wrote something")
    }

    // MARK: - Server episodes (the flag the server holds)

    @Test("server episode: flag set is the true end, a fraction within the threshold is not")
    func serverEpisode() {
        let flagged = ProgressMark.serverState(isFinished: true, fraction: 0.5, duration: Self.duration, tail: 0)
        #expect(ProgressMark.markGesture(atTrueEnd: flagged == .played) == .markUnplayed)
        let shown = ProgressMark.serverState(isFinished: false, fraction: 0.99, duration: Self.duration, tail: Self.tail)
        #expect(shown == .played, "the row must show the episode as played")
        let trueEnd = ProgressMark.serverState(isFinished: false, fraction: 0.99, duration: Self.duration, tail: 0)
        #expect(ProgressMark.markGesture(atTrueEnd: trueEnd == .played) == .markPlayed)
    }

    // MARK: - Server books (BookProgress as the library builds it)

    private static func book(fraction: Double, flag: Bool) -> BookProgress {
        BookProgress(fraction: fraction, isFinished: flag, lastUpdate: 0, currentTime: fraction * duration)
            .judged(duration: duration, tail: tail)
    }

    @Test("server book before the threshold, within the threshold, at the true end, with flag")
    func serverBook() {
        #expect(Self.book(fraction: 0.5, flag: false).markGesture == .markPlayed)
        let inTail = Self.book(fraction: 3_540 / Self.duration, flag: false)
        #expect(inTail.countsAsFinished, "the row must show the book as finished")
        #expect(inTail.markGesture == .markPlayed)
        #expect(Self.book(fraction: 1, flag: false).markGesture == .markUnplayed,
                "numbers that say complete are the true end")
        #expect(Self.book(fraction: 0.2, flag: true).markGesture == .markUnplayed,
                "the server's flag is the true end")
    }

    // MARK: - Catalog books (mark on the device)

    @Test("catalog book: flag is the true end, the threshold stands beside it")
    func catalogBook() {
        func progress(_ position: Double, marked: Double? = Self.duration) -> BookProgress {
            BookProgress.fromDeviceMark(position: position, updatedAtMs: Self.now, markedDuration: marked,
                                        itemDuration: Self.duration, tail: Self.tail)
        }
        #expect(progress(1_800).markGesture == .markPlayed)
        let inTail = progress(3_540)
        #expect(inTail.countsAsFinished, "the page must show the book as finished")
        #expect(!inTail.isFinished)
        #expect(inTail.markGesture == .markPlayed)
        #expect(progress(Self.duration).markGesture == .markUnplayed)
        #expect(progress(ProgressMark.playedSentinel, marked: nil).markGesture == .markUnplayed)
    }

    // MARK: - Fence: every toggle in a view asks the rule

}
