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
}
