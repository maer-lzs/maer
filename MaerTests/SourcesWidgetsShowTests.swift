// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import UIKit
@testable import Maer

/// What the requests from outside start, what the lock screen and the
/// widget show, and what a silent push answers.
struct SourcesWidgetsShowTests {
    private func code(_ path: String) throws -> String {
        try FetchAnswerTests.squeezedSource(path)
    }

    // MARK: Continue and a named title

    @Test("a later continue replaces a named title that still waits")
    @MainActor
    func aLaterContinueReplacesTheNamedTitle() {
        let kept = (ResumeRequest.pending, ResumeRequest.pendingItemId, ResumeRequest.askedAt)
        defer {
            ResumeRequest.pending = kept.0
            ResumeRequest.pendingItemId = kept.1
            ResumeRequest.askedAt = kept.2
        }
        ResumeRequest.pending = false
        ResumeRequest.pendingItemId = "li_named_earlier"
        ResumeRequest.askContinue()
        #expect(ResumeRequest.pendingItemId == nil, "the title named earlier starts instead of the one heard last")
        #expect(ResumeRequest.pending)
    }

    // MARK: A tap on a new episode at a cold start

    // MARK: The lock screen after a change of server

    @Test("a found entity holds only under the register it was found under")
    @available(iOS 27, *)
    func aFoundEntityHoldsUnderItsRegister() {
        let at = Date(timeIntervalSince1970: 1_000)
        #expect(!NowPlayingEntities.holds(itemId: "a", identifiers: 1, generation: 1, at: at,
                                          for: "a", generation: 2, now: at),
                "after a sign out or a change of server the old outward id stays on the lock screen")
        #expect(NowPlayingEntities.holds(itemId: "a", identifiers: 1, generation: 1, at: at,
                                         for: "a", generation: 1, now: at.addingTimeInterval(3_600)),
                "a found entity holds for its title under the same register")
        #expect(!NowPlayingEntities.holds(itemId: "a", identifiers: 1, generation: 1, at: at,
                                          for: "b", generation: 1, now: at))
    }

    // MARK: The widget after the app ended

    @Test("a playback that ended with the app leaves a paused snapshot at the step it reached")
    func anEndedPlaybackPauses() throws {
        let now = 10_000.0
        let playing = try #require(WidgetSnapshot.of(itemId: "li_a", title: "A", author: nil, kindSymbol: "book",
                                                     isLive: false, position: 0, duration: 600, rate: 1,
                                                     isPlaying: true, now: now, minutesAhead: 5, remaining: { _ in nil }))
        let at = Date(timeIntervalSince1970: now + 125)
        let stopped = playing.stopped(at: at)
        #expect(!stopped.isPlaying, "the widget runs on for an hour after the app was swiped away")
        #expect(stopped.steps == nil)
        #expect(stopped.fraction == playing.shown(at: at).fraction, "the paused widget shows another place than reached")
        #expect(stopped.itemId == "li_a")
    }

    /// Both the start of the app (after an end without the notice) and its
    /// end run this step.
    @Test("the step of the app's start and end pauses a widget left playing, and leaves a paused one")
    @MainActor
    func theStepPausesTheWidget() throws {
        let own = try OwnFolder()
        defer { own.remove() }
        try AppGroup.$ownContainer.withValue(own.url) {
            MaerApp.stopWidgetPlayback()
            #expect(WidgetSnapshot.load() == nil, "a widget appears where none was")
            let playing = try #require(WidgetSnapshot.of(itemId: "li_a", title: "A", author: nil, kindSymbol: "book",
                                                         isLive: false, position: 60, duration: 600, rate: 1, isPlaying: true,
                                                         now: Date().timeIntervalSince1970, minutesAhead: 5, remaining: { _ in nil }))
            playing.save()
            try #require(WidgetSnapshot.load()?.isPlaying == true, "the precondition: the widget plays")
            MaerApp.stopWidgetPlayback()
            let stopped = try #require(WidgetSnapshot.load())
            #expect(!stopped.isPlaying, "a widget plays on that no player plays")
            #expect(stopped.itemId == "li_a")
            let file = try #require(WidgetSnapshot.snapshotURL)
            let paused = try Data(contentsOf: file)
            MaerApp.stopWidgetPlayback()
            #expect(try Data(contentsOf: file) == paused, "a paused widget changes")
        }
    }

    // MARK: The answer to a silent push

    @Test("a silent push that asked no carrier answers no data")
    func aPushWithoutCarrierAnswersNoData() {
        #expect(AppDelegate.pushResult(asked: 0) == .noData, "a push that fetched nothing claims new data")
        #expect(AppDelegate.pushResult(asked: 2) == .newData)
    }

    // MARK: The rows a query of Siri or the search reads

    @Test("a kept reading holds while nothing was written on its connection")
    func aKeptReadingHolds() {
        // Both objects live to the end, so their identities differ.
        let first = NSObject()
        let second = NSObject()
        let connection = ObjectIdentifier(first)
        let key = LibraryRowStore.ReadKey(connection: connection, changes: 7)
        #expect(BookQuery.memoHolds(cached: key, now: key), "every query reads the whole library from the disk")
        #expect(!BookQuery.memoHolds(cached: key, now: LibraryRowStore.ReadKey(connection: connection, changes: 8)))
        #expect(!BookQuery.memoHolds(cached: key, now: LibraryRowStore.ReadKey(connection: ObjectIdentifier(second), changes: 7)))
        #expect(!BookQuery.memoHolds(cached: nil, now: key))
        withExtendedLifetime((first, second)) {}
    }

    @Test("two queries read the rows once, a write reads them again")
    func twoQueriesReadOnce() async throws {
        let store = try await LibraryRowStore(connection: try SQLiteConnection(path: ":memory:"))
        _ = try await store.replaceAll(LibraryDiskCache(items: [Self.item("a"), Self.item("b")], progress: [:]))
        _ = await BookQuery.read(rows: store)
        let second = await BookQuery.read(rows: store)
        #expect(second?.map(\.id) == ["a", "b"])
        #expect(await BookQuery.diskReads(of: store) == 1, "the second query read the whole library again")
        _ = try await store.replaceAll(LibraryDiskCache(items: [Self.item("a"), Self.item("b"), Self.item("c")], progress: [:]))
        let after = await BookQuery.read(rows: store)
        #expect(after?.map(\.id) == ["a", "b", "c"], "a kept reading hides a write")
        #expect(await BookQuery.diskReads(of: store) == 2)
    }

    static func item(_ id: String) -> Maer.LibraryItem {
        Maer.LibraryItem(id: id,
                    media: LibraryItemMedia(metadata: LibraryItemMetadata(title: id, authorName: "A", narratorName: nil,
                                                                          seriesName: nil, genres: nil, publishedYear: nil,
                                                                          description: nil),
                                            duration: 10, chapters: nil, tracks: nil),
                    addedAt: 1)
    }
}
#endif
