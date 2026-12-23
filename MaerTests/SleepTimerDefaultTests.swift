// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import Foundation
@testable import Maer

/// The sleep timer remembers the duration it was last started with. Whoever
/// sets the same thirty minutes every evening finds it at the top, instead of
/// hitting the same row every time.
struct SleepTimerDefaultTests {

    @Test("nothing remembered is no offer, and a zero is never remembered", .ownStores)
    func nothingRememberedIsNoOffer() {
        #expect(AppStorageKeys.sleepTimerRemembered == nil, "an empty store offers a duration nobody chose")
        AppStorageKeys.rememberSleepTimer(minutes: 0)
        #expect(AppStorageKeys.sleepTimerRemembered == nil, "a zero is offered as a duration")
        for minutes in [30.0, 45] {
            AppStorageKeys.rememberSleepTimer(minutes: minutes)
            #expect(AppStorageKeys.sleepTimerRemembered == minutes)
        }
    }

    /// It is remembered at the ONE place where a clock duration starts, so
    /// the menu and the drive page offer the same; the end of a chapter or
    /// track is no duration and means something else for every title.
    @Test("a start by the clock is remembered, one to the end of a chapter or track is not", .ownStores)
    @MainActor
    func theStartRemembersIt() async throws {
        let host = try TitleHost(chapters: [ABSChapter(id: 0, start: 0, end: 30, title: "One"), ABSChapter(id: 1, start: 30, end: 60, title: "Two")])
        defer { host.remove() }
        let model = try await host.player("sleep-\(UUID().uuidString)")
        defer { model.stop() }
        model.startSleepTimer(minutes: 20)
        #expect(AppStorageKeys.sleepTimerRemembered == 20)
        model.startSleepTimerUntilChapterEnd()
        #expect(model.sleepUntilChapterEnd, "the precondition: the timer runs to the chapter's end")
        #expect(AppStorageKeys.sleepTimerRemembered == 20, "the rest of a chapter was remembered")
        model.startSleepTimerUntilTrackEnd()
        #expect(model.sleepUntilTrackEnd, "the precondition: the timer runs to the track's end")
        #expect(AppStorageKeys.sleepTimerRemembered == 20, "the rest of a track was remembered")
    }

    /// The only chapter starts at ten seconds: the loaded title stands
    /// before it, in no chapter.
    private static let lateChapter = [ABSChapter(id: 0, start: 10, end: 60, title: "One")]

    /// Starts thirty minutes on a playing model, taps `choice`, ends the
    /// second that ran meanwhile and expects it counted.
    @MainActor
    private func expectsTheTimerToCount(_ model: PlayerViewModel, after choice: () -> Void) async {
        let timer = HandTimer()
        defer {
            model.stop()
            timer.end()
        }
        model.sleepTickPause = { await timer.pause($0) }
        model.isPlaying = true
        model.startSleepTimer(minutes: 30, remember: false)
        await eventually("the timer waits for its next second") { timer.seconds == [1] }
        choice()
        #expect(!model.sleepUntilChapterEnd && !model.sleepUntilTrackEnd, "the timer runs to an end nobody knows")
        timer.end()
        await eventually("the running timer counts on") { model.sleepTimerRemaining == 30 * 60 - 1 }
    }

    @Test("a sleep until the end of the chapter, chosen where no chapter runs, leaves the running timer counting", .ownStores, .ownWidgetFiles)
    @MainActor
    func noChapterKeepsTheTimer() async throws {
        let host = try TitleHost(chapters: Self.lateChapter)
        defer { host.remove() }
        let model = try await host.player("sleep-gap-\(UUID().uuidString)")
        #expect(!model.chapters.isEmpty && model.currentChapter == nil, "the precondition: the title has a chapter, and none runs here")
        await expectsTheTimerToCount(model) { model.startSleepTimerUntilChapterEnd() }
    }

    @Test("a sleep until the end of the track, chosen where that end is unknown, leaves the running timer counting", .ownStores, .ownWidgetFiles)
    @MainActor
    func noTrackEndKeepsTheTimer() async {
        let model = PlayerViewModel(provider: MockProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        #expect(model.currentTrackEndTime() == nil, "the precondition: the model knows no track")
        await expectsTheTimerToCount(model) { model.startSleepTimerUntilTrackEnd() }
    }

    @Test("the menu offers the end of the chapter only while a chapter runs, and never for a song", .ownStores, .ownWidgetFiles)
    @MainActor
    func theMenuOffersARunningChapter() async throws {
        let host = try TitleHost(chapters: Self.lateChapter)
        defer { host.remove() }
        let before = try await host.player("sleep-gap-\(UUID().uuidString)")
        defer { before.stop() }
        #expect(before.currentChapter == nil, "the precondition: no chapter runs here")
        #expect(!before.canSleepUntilChapterEnd, "the menu offers the end of a chapter that does not run")
        host.chapters = [ABSChapter(id: 0, start: 0, end: 60, title: "One")]
        let inside = try await host.player("sleep-in-\(UUID().uuidString)")
        defer { inside.stop() }
        #expect(inside.canSleepUntilChapterEnd, "the menu hides the end of the running chapter")
        let song = try await host.player("sub:song:sleep")
        defer { song.stop() }
        #expect(song.currentChapter != nil, "the precondition: the song has a running chapter")
        #expect(!song.canSleepUntilChapterEnd, "a song offers the end of a chapter")
    }
}
