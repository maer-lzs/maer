// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A finished title has nothing left to resume (its saved position is the
/// end), so a deliberate play restarts it from the beginning. But a silent
/// session restore must never reset it.
struct CompletedResumeTests {
    @Test("deliberate play of a finished title restarts")
    func finishedAutoplayRestarts() {
        #expect(PlayerCoordinator.resolvesToRestart(explicitRestart: false, autoplay: true, isFinished: true))
    }

    @Test("silent restore of a finished title does NOT restart")
    func finishedSilentRestoreKeeps() {
        #expect(!PlayerCoordinator.resolvesToRestart(explicitRestart: false, autoplay: false, isFinished: true))
    }

    @Test("an unfinished title resumes (no restart) whether or not autoplay")
    func unfinishedResumes() {
        #expect(!PlayerCoordinator.resolvesToRestart(explicitRestart: false, autoplay: true, isFinished: false))
        #expect(!PlayerCoordinator.resolvesToRestart(explicitRestart: false, autoplay: false, isFinished: false))
    }

    @Test("an explicit restart always restarts")
    func explicitRestartWins() {
        #expect(PlayerCoordinator.resolvesToRestart(explicitRestart: true, autoplay: false, isFinished: false))
    }

    // MARK: - A fixed-minutes sleep timer carries across item changes

    @Test("a running fixed-minutes timer carries to the next title")
    func fixedTimerCarries() {
        #expect(PlayerCoordinator.carriedSleepRemaining(remaining: 600, untilChapterEnd: false, untilTrackEnd: false) == 600)
    }

    @Test("no timer / zero does not carry")
    func noTimerNoCarry() {
        #expect(PlayerCoordinator.carriedSleepRemaining(remaining: nil, untilChapterEnd: false, untilTrackEnd: false) == nil)
        // A sleep bound to the chapter or track ends with the title, fixed minutes do not.
        #expect(PlayerCoordinator.sleepEndsWithTitle(untilChapterEnd: true, untilTrackEnd: false))
        #expect(PlayerCoordinator.sleepEndsWithTitle(untilChapterEnd: false, untilTrackEnd: true))
        #expect(!PlayerCoordinator.sleepEndsWithTitle(untilChapterEnd: false, untilTrackEnd: false))
        #expect(PlayerCoordinator.carriedSleepRemaining(remaining: 0, untilChapterEnd: false, untilTrackEnd: false) == nil)
    }

    @Test("a position-based timer (chapter/track end) does NOT carry — it is bound to the item")
    func positionTimerDoesNotCarry() {
        #expect(PlayerCoordinator.carriedSleepRemaining(remaining: 120, untilChapterEnd: true, untilTrackEnd: false) == nil)
        #expect(PlayerCoordinator.carriedSleepRemaining(remaining: 120, untilChapterEnd: false, untilTrackEnd: true) == nil)
    }

    nonisolated enum Sleep: CaseIterable { case none, chapterEnd, trackEnd }

    /// The advance at a title's end asks the sleep before it opens the next
    /// title: a sleep until the end of the chapter or of the track ends there.
    @Test("a title that ends under a sleep until its chapter's or its track's end opens nothing after it; without the sleep the next begins",
          .ownStores, .ownWidgetFiles, arguments: Sleep.allCases)
    @MainActor
    func theAdvanceAsksTheSleepFirst(sleep: Sleep) async throws {
        let rig = try ChapterEntryWayTests.Rig(stand: 450)
        defer { rig.end() }
        let next = "way-next-\(UUID().uuidString)"
        rig.titles = [next]
        try await Reachability.$assumed.withValue(true) {
            await rig.coordinator.open(item: ChapterEntryWayTests.Rig.title(rig.bookId), autoplay: false, preservesContext: true, origin: .mirror)
            rig.coordinator.orders.playLast(next)
            let model = try #require(rig.coordinator.viewModel, "the precondition: the book opened")
            switch sleep {
            case .none: break
            case .chapterEnd:
                model.startSleepTimerUntilChapterEnd()
                try #require(model.sleepUntilChapterEnd, "the precondition: the sleep runs to the chapter's end")
            case .trackEnd: model.sleepUntilTrackEnd = true
            }
            let titleEnded = try #require(model.onBookFinished, "the precondition: the end reaches the coordinator")
            titleEnded(rig.bookId)
        }
        guard sleep != .none else {
            await eventually("the next title opened") { rig.coordinator.activeItem?.id == next }
            return
        }
        for _ in 0..<20 { await Task.yield() }
        #expect(!rig.coordinator.isChangingTitle, "the next title opens although the sleep ended with this one")
        #expect(rig.coordinator.activeItem?.id == rig.bookId)
        #expect(rig.coordinator.orders.ids == [next], "the next title left Up Next unplayed")
        #expect(rig.coordinator.viewModel?.sleepUntilChapterEnd == false, "the sleep waits for a chapter that is over")
        #expect(rig.coordinator.viewModel?.sleepUntilTrackEnd == false, "the sleep waits for a track that is over")
    }
}
#endif
