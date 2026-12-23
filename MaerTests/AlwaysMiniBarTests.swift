// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import SwiftUI
import Testing
@testable import Maer

/// The mini player always stands. Without a loaded title it shows the first
/// order waiting in Up Next, else the title heard last, else that nothing
/// waits; a tap opens Up Next. And the gain's line says it gives way where
/// a strong preset lifts the sound.
@MainActor
struct AlwaysMiniBarTests {
    @Test("without a session the bar shows the first order waiting, else the title heard last, else nothing waiting")
    func whatTheBarShows() {
        #expect(MiniBarFill.of(hasSession: true, waiting: ["a"], lastPlayed: "b") == .session)
        #expect(MiniBarFill.of(hasSession: false, waiting: ["a", "c"], lastPlayed: "b") == .waiting("a"))
        #expect(MiniBarFill.of(hasSession: false, waiting: [], lastPlayed: "b") == .lastPlayed("b"))
        #expect(MiniBarFill.of(hasSession: false, waiting: [], lastPlayed: nil) == .empty)
        #expect(MiniBarFill.of(hasSession: false, waiting: [], lastPlayed: "") == .empty)
    }

    @Test("the space under the pages counts the mini player always, and only the full player takes it away")
    func thePagesLeaveRoomForTheBar() {
        for tabsBelow in [true, false] {
            #expect(BottomBarReserve.underPages(fullPlayerShown: false, tabsBelow: tabsBelow)
                    == BottomBarReserve.total(hasMiniPlayer: true, tabsBelow: tabsBelow))
            #expect(BottomBarReserve.underPages(fullPlayerShown: true, tabsBelow: tabsBelow) == 0)
        }
        #expect(BottomBarReserve.underPages(fullPlayerShown: false, tabsBelow: false) >= MiniBarSurface.contentHeight(slim: true))
    }

    @Test("an idle bar takes the mini player's height, whatever it names", arguments: [MiniBarFill.empty, .waiting("a"), .lastPlayed("b")])
    func theIdleBarStands(fill: MiniBarFill) {
        let drawn = DrawnSurface.size(IdleMiniBar(fill: fill, title: nil, onOpenQueue: {}), width: 380)
        #expect(drawn.height == MiniBarSurface.contentHeight(slim: false) + 12)
    }

    @Test("the line under the gain says it gives way under a strong preset, in English and German")
    func theGainLineSaysItGivesWay() {
        let key = SoundChoiceSections.gainHint.key
        #expect(CountPluralTests.said(key, "en")
                == "Raises the volume by up to 6 dB, about two steps of the volume buttons, less with a strong sound preset. A limiter keeps loud passages from distorting.")
        #expect(CountPluralTests.said(key, "de")
                == "Hebt die Lautstärke um bis zu 6 dB an, etwa zwei Stufen der Lautstärketasten, bei starker Klangeinstellung weniger. Ein Begrenzer hält laute Stellen frei von Verzerrung.")
    }
}
#endif
