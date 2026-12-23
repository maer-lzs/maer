// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The tab bar follows the system's own bars: upright at the edge the system
/// names (a folded iPhone Duo names the trailing one), at the bottom
/// everywhere else, and there is one tab bar in the app.
struct TabBarPlacementTests {

    @Test("the bar stands where the system stands its bars upright, otherwise at the bottom")
    func theBarFollowsTheSystem() {
        #expect(TabBarPlacement.of(verticalBarSide: nil) == .bottom)
        #expect(TabBarPlacement.of(verticalBarSide: .trailing) == .side(.trailing))
        #expect(TabBarPlacement.of(verticalBarSide: .leading) == .side(.leading))
        #expect(!TabBarPlacement.bottom.isSide)
        #expect(TabBarPlacement.side(.trailing).isSide)
    }

    @Test("at the side only where the system keeps a column free at the edge")
    func theSideNeedsAFreeColumn() {
        // Folded upright: the status column keeps 84 pt free at the right.
        #expect(TabBarPlacement.side(systemEdge: .trailing, freeColumn: 84) == .trailing)
        // Folded on its side: an edge, but nothing free at it (the bar slid
        // off the screen).
        #expect(TabBarPlacement.side(systemEdge: .trailing, freeColumn: 0) == nil)
        #expect(TabBarPlacement.side(systemEdge: .trailing, freeColumn: 43) == nil)
        #expect(TabBarPlacement.side(systemEdge: nil, freeColumn: 84) == nil)
    }

    /// One form of the settings for both postures of the Duo: beside the
    /// side column over the whole window with a column of their own; a
    /// sheet in a wide window floated over the fold and kept no column free.
    @Test("the settings stand beside the column over the whole window, folded as well as unfolded, with the bar at the bottom as a sheet")
    func theSettingsTakeTheWindowBesideTheColumn() {
        #expect(SettingsPresentation.of(.side(.trailing)) == .fullScreen)
        #expect(SettingsPresentation.of(.side(.leading)) == .fullScreen)
        #expect(SettingsPresentation.of(.bottom) == .sheet)
    }

    @Test("one calculation for library and sheet: the column hits the axis also where its strip ends before the window edge")
    func oneReckoningForLibraryAndSheet() {
        var reading = ReservedStrip()
        reading.axisShift = -6
        reading.windowMaxX = 466
        // The library's strip ends at the window's edge.
        #expect(reading.shift(stripMaxX: 466) == -6)
        // The settings sheet's strip ended 8 pt short (measured on the
        // folded Duo): the column moves those 8 pt back onto the axis.
        #expect(reading.shift(stripMaxX: 458) == 2)
        // Unmeasured, the shift stays the axis alone.
        #expect(ReservedStrip(axisShift: -6).shift(stripMaxX: 458) == -6)
    }

    @Test("the axis of the status glyphs lies on the measured glyphs in both postures of the Duo")
    func theStatusAxisMatchesBothPostures() {
        // Folded: column from 382, 84 wide, glyphs measured at 418.1.
        #expect(abs(StatusColumnAxis.x(columnMinX: 382, columnWidth: 84) - 418.1) < 1)
        // Open on its side: column from 867, 84 wide, glyphs at 903.7.
        #expect(abs(StatusColumnAxis.x(columnMinX: 867, columnWidth: 84) - 903.7) < 1)
        // Not the column's middle, which lay 6 pt off.
        #expect(abs(StatusColumnAxis.x(columnMinX: 867, columnWidth: 84) - 909) > 5)
    }

}
#endif
