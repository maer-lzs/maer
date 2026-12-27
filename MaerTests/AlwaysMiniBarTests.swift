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

    /// The folded bar at the bottom of a window: `ImageRenderer` leaves out
    /// what lies on glass, and the top of a window is kept free.
    private static func folded(_ type: DynamicTypeSize) async throws -> DrawnSurface.Pixels {
        let bar = VStack(spacing: 0) {
            Spacer(minLength: 0)
            IdleMiniBar(fill: .empty, title: nil, compact: true, onOpenQueue: {})
        }
        .environment(\.dynamicTypeSize, type)
        .ignoresSafeArea()
        return try await DrawnSurface.inWindow(bar, size: CGSize(width: 64, height: 160)) { window in
            try #require(await eventually("the sign is drawn") {
                guard let drawn = try? DrawnSurface.pixels(window) else { return false }
                let ink = (24..<40).flatMap { x in (122..<138).map { drawn[x, $0].brightest } }
                return (ink.max() ?? 0) - (ink.min() ?? 0) > 50
            })
            return try DrawnSurface.pixels(window)
        }
    }

    /// How far from the middle of the circle two drawings differ. The
    /// circle: 12 points from the left edge, 40 wide, in the middle of the
    /// lowest 60 points. A little is left to the glass.
    private static func reach(_ one: DrawnSurface.Pixels, _ other: DrawnSurface.Pixels) -> Double {
        var farthest = 0.0
        for y in 0..<one.height {
            for x in 0..<one.width where abs(one[x, y].brightest - other[x, y].brightest) > 40 {
                farthest = max(farthest, hypot(Double(x) + 0.5 - 32, Double(y) + 0.5 - Double(one.height - 30)))
            }
        }
        return farthest
    }

    /// The folded bar shows its sign alone, so what differs between two text
    /// sizes is the sign, whatever surface lies under it.
    @Test("the sign of the idle bar grows with the text and stays inside its circle", arguments: [DynamicTypeSize.xxxLarge, .accessibility1, .accessibility5])
    func theSignStaysInItsCircle(type: DynamicTypeSize) async throws {
        let usual = try await Self.folded(.large), again = try await Self.folded(.large)
        try #require(Self.reach(usual, again) == 0, "the precondition: one size draws one picture")
        let farthest = Self.reach(usual, try await Self.folded(type))
        #expect(farthest > 0, "the sign grows")
        #expect(farthest < 21.5, "the sign stands \(farthest) points from the middle of a circle of 20")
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
