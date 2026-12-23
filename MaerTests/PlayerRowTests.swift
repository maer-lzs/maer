// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The full player's second row: four buttons for spoken word, five for
/// music, every other tool in "…", the part line opens the parts, and the
/// skip interval is a setting. Which control the view draws for a button and
/// a tool is held by `SurfaceDecisionFenceTests` in `tools/fences`.
struct PlayerRowTests {
    @Test("the row holds speed, or for music the queue and repeat, the sleep timer, the sound and the menu")
    func fourButtons() {
        func row(live: Bool = false, music: Bool = false, side: Bool = false) -> Set<PlayerToolRule.RowButton> {
            PlayerToolRule.rowButtons(isLiveStream: live, isMusic: music, toolsAtSide: side)
        }
        #expect(row() == [.speed, .sleepTimer, .sound, .more])
        #expect(row(music: true) == [.queue, .repeats, .sleepTimer, .sound, .more])
        #expect(row(live: true) == [.sleepTimer, .more])
        #expect(row(side: true) == [.speed, .sound])
        #expect(row(music: true, side: true) == [.repeats, .sound], "the queue stands in the row and the column")
        #expect(row(live: true, side: true).isEmpty)
    }

    @Test("the queue stands exactly once, as a button of the row or as a line of the menu", arguments: [false, true])
    func theQueueStandsOnce(isMusic: Bool) {
        let row = PlayerToolRule.rowButtons(isLiveStream: false, isMusic: isMusic, toolsAtSide: false)
        #expect(row.contains(.queue) != PlayerToolRule.menuHoldsQueue(isMusic: isMusic, tools: [.queue]))
        #expect(!PlayerToolRule.menuHoldsQueue(isMusic: isMusic, tools: [.bookmarks]), "a queue the title does not know")
    }

    @Test("every tool a title knows stands in the side column and in the menu, in one order; the source is a line of its own")
    func everyToolIsReachable() {
        let order: [PlayerToolRule.Tool] = [.queue, .bookmarks, .lyrics, .transcript, .driveMode, .markFinished, .playlist]
        #expect(Set(order) == Set(PlayerToolRule.Tool.allCases).subtracting([.source]), "a tool stands nowhere")
        let all = Set(PlayerToolRule.Tool.allCases)
        #expect(PlayerToolRule.glyphTools(all) == order)
        #expect(PlayerToolRule.menuTools(isMusic: false, tools: all) == order)
        #expect(PlayerToolRule.menuTools(isMusic: true, tools: all) == Array(order.dropFirst()), "for music the queue is a button of the row")
        for tool in order {
            #expect(PlayerToolRule.glyphTools([tool]) == [tool])
            #expect(PlayerToolRule.menuTools(isMusic: false, tools: [tool]) == [tool])
        }
        #expect(PlayerToolRule.glyphTools([.source]).isEmpty)
    }

    @Test("exactly one line opens the parts of a title that has some: the fallback part, or the counter of real chapters")
    func theHeader() {
        for isFallback in [true, false] {
            #expect(PlayerHeaderRule.subtitleOpensParts(isFallback: isFallback, hasParts: true) == isFallback)
            #expect(PlayerHeaderRule.showsCounter(isFallback: isFallback, hasParts: true) == !isFallback)
            #expect(!PlayerHeaderRule.subtitleOpensParts(isFallback: isFallback, hasParts: false))
            #expect(!PlayerHeaderRule.showsCounter(isFallback: isFallback, hasParts: false))
        }
    }

    @Test("the time line keeps only the time left at the accessibility sizes, and where the durations are estimated")
    func theTimeLine() {
        #expect(!PlayerHeaderRule.keepsOnlyTimeLeft(accessibilitySize: false, durationsEstimated: false))
        #expect(PlayerHeaderRule.keepsOnlyTimeLeft(accessibilitySize: true, durationsEstimated: false))
        #expect(PlayerHeaderRule.keepsOnlyTimeLeft(accessibilitySize: false, durationsEstimated: true))
    }

    @Test("both skip widths are kept, each under its own key", .ownStores)
    @MainActor
    func theSkipIsASetting() {
        PlayerViewModel.chooseSkipInterval(60, for: .spokenWord, running: nil)
        #expect(AppStorageKeys.skipIntervalValue == 60 && AppStorageKeys.musicSkipIntervalValue == 10)
        PlayerViewModel.chooseSkipInterval(5, for: .music, running: nil)
        #expect(AppStorageKeys.skipIntervalValue == 60 && AppStorageKeys.musicSkipIntervalValue == 5)
    }
}
#endif
