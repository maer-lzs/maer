// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// A detail page in two columns divides at the fold, its cover leaves the
/// main button above the playback bar, and its two buttons stand whole.
struct DetailColumnsTests {
    @Test("the open Duo divides at the fold, the side column takes only the width of the right column")
    func theOpenDuoDividesAtTheFold() {
        // Measured on the open Duo: window 951, fold 455.5 to 495.5, the page
        // ends at the side column (867).
        let columns = FoldSplit.columns(contentMinX: 0, contentWidth: 867, fold: 455.5...495.5, windowWidth: 951)
        #expect(columns == .init(leading: 455.5, gap: 40, trailing: 371.5))
    }

    @Test("without a fold the middle of the display divides, not that of the page")
    func withoutAFoldTheDisplayMiddle() {
        // An iPad in landscape: the page spans the window.
        #expect(FoldSplit.columns(contentMinX: 0, contentWidth: 1366, fold: nil, windowWidth: 1366)
                == .init(leading: 683, gap: 0, trailing: 683))
        // A page that leaves a side column free still divides at the display's middle.
        #expect(FoldSplit.columns(contentMinX: 0, contentWidth: 867, fold: nil, windowWidth: 951)
                == .init(leading: 475.5, gap: 0, trailing: 391.5))
    }

    @Test("a fold outside the page pushes no column below zero")
    func aFoldOutsideThePageStaysInside() {
        let columns = FoldSplit.columns(contentMinX: 100, contentWidth: 300, fold: 20...60, windowWidth: 951)
        #expect(columns.leading == 0 && columns.gap == 0 && columns.trailing == 300)
    }

    @Test("the cover takes its size once from the room, never from what stands below it")
    func theCoverTakesItsSizeFromTheRoom() {
        // Folded Duo upright: 678 high, 412 for the column; a share of the
        // height below the cover's top.
        #expect(DetailCoverSide.side(columnWidth: 412, height: 678, top: 48) == 346)
        // iPhone 17: the full width fits.
        #expect(DetailCoverSide.side(columnWidth: 370, height: 874, top: 78) == 370)
        // Never under the minimum, never over the column.
        #expect(DetailCoverSide.side(columnWidth: 407, height: 300, top: 60) == DetailCoverSide.minimum)
        #expect(DetailCoverSide.side(columnWidth: 120, height: 400, top: 60) == 120)
        // Whole points: the side lands on the pixel it asks for.
        #expect(DetailCoverSide.side(columnWidth: 500, height: 701, top: 0).truncatingRemainder(dividingBy: 1) == 0)
    }

    /// Drawn: the ink of a track's number begins at the edge of its row,
    /// with one digit and with two.
    @Test("a track's number leads its column, so the first mark stands at the list's edge", arguments: [1, 12])
    @MainActor
    func everyListsFirstMarkStandsAtTheGutter(number: Int) throws {
        let row = TrackRowLabel(lead: .number(number), title: "Title").frame(width: 300).background(Color.white)
        let drawn = try DrawnSurface.pixels(row, scale: 2)
        let first = (0..<drawn.width).first { x in (0..<drawn.height).contains { drawn[x, $0].brightest < 200 } }
        #expect(try #require(first) <= 8, "the number begins \(first ?? -1) pixels from the edge")
    }

    /// Drawn in a window of the open Duo: the leading column red, the
    /// trailing one blue, white between them.
    @Test("both columns stand equally far from the fold, without a fold from the middle of the display",
          arguments: [CGFloat(455.5), 475.5])
    @MainActor
    func bothColumnsStandEquallyFarFromTheFold(foldStart: CGFloat) async throws {
        #expect(FoldColumns<EmptyView, EmptyView>.foldMargin + FoldSplit.pageGutter == FoldSplit.foldDistance)
        let fold: ClosedRange<CGFloat>? = foldStart == 455.5 ? 455.5...495.5 : nil
        let page = FoldColumns { _ in Color.red } trailing: { _ in Color.blue }
            .environment(\.foldLine, FoldLine(fold: fold, windowWidth: 951))
            .ignoresSafeArea()
        let middle = try await DrawnSurface.inWindow(page, size: CGSize(width: 951, height: 100)) { window in
            let drawn = try DrawnSurface.pixels(window)
            return (0..<drawn.width).map { drawn[$0, 50] }
        }
        let lastRed = try #require(middle.lastIndex { $0.red > 200 && $0.blue < 100 })
        let firstBlue = try #require(middle.firstIndex { $0.blue > 200 && $0.red < 100 })
        let margin = FoldColumns<EmptyView, EmptyView>.foldMargin
        #expect(abs(CGFloat(lastRed + 1) - (foldStart - margin)) <= 1, "the leading column ends at \(lastRed + 1)")
        #expect(abs(CGFloat(firstBlue) - ((fold?.upperBound ?? foldStart) + margin)) <= 1, "the trailing column begins at \(firstBlue)")
    }

    /// A layout pass in the model of the measured loop: the cover lands on a
    /// third of a point, and the measured height below it moves by the
    /// part of its side that the pixel grid swallows.
    private static func measuredBelow(side: CGFloat) -> CGFloat {
        let landed = (side * 3).rounded() / 3
        return 305 + (side - landed) * 3
    }

    /// The full player's measured layout in the model: the cover takes the
    /// height the controls leave, in whole points.
    private static func sideLeft(by kept: CGFloat) -> CGFloat {
        min(412, 678 - kept - 126.5).rounded(.down)
    }

    @Test("a measured size settles after finitely many passes")
    func aMeasuredHeightSettlesAfterFinitelyManyPasses() {
        // Unsettled, the model swings without end: the loop a measuring
        // page showed (100 % CPU, the setters on the main thread).
        var raw: CGFloat = 0
        var rawSides: Set<CGFloat> = []
        for _ in 0..<20 {
            let side = min(412, 678 - raw - 126.5)
            rawSides.insert(side)
            raw = Self.measuredBelow(side: side)
        }
        #expect(rawSides.count > 1, "the model does not show the swing it stands for")
        // Settled: whole-point sides and a change under a point kept out.
        var kept: CGFloat = 0
        var passes = 0
        var lastSide: CGFloat = -1
        while passes < 20 {
            let side = Self.sideLeft(by: kept)
            let next = DetailCoverSide.settled(kept, measured: Self.measuredBelow(side: side))
            passes += 1
            if side == lastSide && next == kept { break }
            lastSide = side
            kept = next
        }
        #expect(passes < 5, "the layout did not come to rest: \(passes) passes")
    }

    @Test("an oscillation from one point on also ends: the kept height returns to no abandoned value")
    func aSwingOfWholePointsEndsToo() {
        // A layout that answers a large cover with a tall height and a small
        // cover with a short one, 4 pt apart: the height shrinks the cover,
        // the cover shrinks the height, and back; unsettled it flips for ever.
        func measured(side: CGFloat) -> CGFloat { side >= 249 ? 305 : 301 }
        var kept: CGFloat = 0
        var seen: [CGFloat] = []
        for _ in 0..<20 {
            let side = min(412, 678 - kept - 126).rounded(.down)
            kept = DetailCoverSide.settled(kept, measured: measured(side: side))
            seen.append(kept)
        }
        #expect(Set(seen.suffix(10)).count == 1, "the kept height still moves: \(seen)")
        #expect(seen == seen.sorted(), "the kept height went back: \(seen)")
        // Shorter measurements under the kept height never lower it.
        #expect(DetailCoverSide.settled(305, measured: 301) == 305)
        #expect(DetailCoverSide.settled(305, measured: 305.4) == 305)
        #expect(DetailCoverSide.settled(305, measured: 306.2) == 307)
        // A first pass that measured the block taller than it settles is let
        // go once the drop is clear: the player's controls, 330 then 301.
        #expect(DetailCoverSide.settled(330, measured: 301.4) == 302)
        #expect(DetailCoverSide.settled(305, measured: 305 - DetailCoverSide.shrinkStep + 0.5) == 305)
    }

    @Test("two buttons side by side only where both have full room")
    func twoButtonsSideBySideOnlyWhereTheyFit() {
        let standard = DetailButtonRow.sideBySideMinWidth
        #expect(DetailButtonRow.stacked(width: 342, needs: standard))
        #expect(!DetailButtonRow.stacked(width: 407, needs: standard))
        #expect(!DetailButtonRow.stacked(width: standard, needs: standard))
        // Large type: the same column stacks them.
        #expect(DetailButtonRow.stacked(width: 407, needs: standard * 1.35))
    }

    @Test("between a full row and stacked, the two buttons just fit in one row")
    func theCompactRowStandsBetween() {
        let full = DetailButtonRow.sideBySideMinWidth, compact = DetailButtonRow.compactMinWidth
        #expect(DetailButtonRow.form(width: 380, needs: full, compactNeeds: compact) == .sideBySide)
        #expect(DetailButtonRow.form(width: 342, needs: full, compactNeeds: compact) == .compact)
        #expect(DetailButtonRow.form(width: 240, needs: full, compactNeeds: compact) == .stacked)
        // Large type scales both needs: the same width stacks.
        #expect(DetailButtonRow.form(width: 342, needs: full * 1.35, compactNeeds: compact * 1.35) == .stacked)
    }

    @Test("the cover always stands as a card, even where the full width fits")
    func theCoverIsACard() {
        // iPhone 17: the full width would fit; a card with the gap at its sides.
        #expect(DetailCoverCard.form(width: 402, height: 874, safeTop: 62)
                == .init(side: 402 - 2 * DetailCoverCard.gap, top: 62 + DetailCoverCard.gap))
        // Folded Duo upright: smaller than the page, a card under the status bar.
        let card = DetailCoverCard.form(width: 412, height: 678, safeTop: 32)
        #expect(card.top == 32 + DetailCoverCard.gap)
        #expect(card.side == DetailCoverSide.side(columnWidth: 412 - 2 * DetailCoverCard.gap, height: 678,
                                                  top: card.top))
        #expect(card.side < 412 - 2 * DetailCoverCard.gap + 1)
    }

    @Test("the large player fits one view: the cover gives way down to zero, the controls never")
    func thePlayerFitsOneView() {
        // Upright: as wide as the bar, never taller than the area the
        // controls leave, down to nothing; the book page keeps its minimum.
        #expect(PlayerFit.uprightCover(barWidth: 302, areaHeight: 400) == 302)
        #expect(PlayerFit.uprightCover(barWidth: 302, areaHeight: 266.6) == 266)
        #expect(PlayerFit.uprightCover(barWidth: 302, areaHeight: -12) == 0)
        // The bar takes the cover's width, one width for both; a cover that
        // gave way below the minimum leaves the bar its own room.
        #expect(PlayerFit.uprightBar(coverSide: 266) == 266)
        #expect(PlayerFit.uprightBar(coverSide: PlayerFit.barMinimum) == PlayerFit.barMinimum)
        #expect(PlayerFit.uprightBar(coverSide: 120) == nil)
        #expect(DetailCoverSide.side(columnWidth: 402, height: 340, top: 80) == 160)
        // Across without a fold: the fixed side, smaller where the height is.
        #expect(PlayerFit.sideBySideCover(fixed: 300, viewportHeight: 360, margin: 16) == 300)
        #expect(PlayerFit.sideBySideCover(fixed: 300, viewportHeight: 250, margin: 16) == 218)
        // Controls that alone exceed the view are reported.
        #expect(PlayerFit.controlsOverflow(controls: 700, viewportHeight: 700, margin: 16))
        #expect(!PlayerFit.controlsOverflow(controls: 400, viewportHeight: 700, margin: 16))
    }

    @Test("the drag handle stands just below the status bar, the cover its gap below that")
    func theHandleStandsUnderTheStatusBar() {
        // iPhone 17: reserved top edge 62 pt.
        #expect(PlayerGrabHandle.top(topInset: 62) == 56)
        #expect(PlayerGrabHandle.coverTop(topInset: 62) == 73)
        // No reserved edge: never closer to the display's edge than 6 pt.
        #expect(PlayerGrabHandle.top(topInset: 0) == 6)
        #expect(PlayerGrabHandle.coverTop(topInset: 0) == 23)
    }

    @Test("the player's cover, opened, stands equally far from the outer edge and the visible fold")
    func theCoverStandsMidwayToTheVisibleFold() {
        // The open Duo: band 455.5 to 495.5, the visible fold in its middle.
        let fold: ClosedRange<CGFloat> = 455.5...495.5
        let margin = FoldSplit.foldDistance - FoldSplit.pageGutter
        let column = fold.lowerBound - margin
        let side = column - 32
        let left = column / 2 + FoldSplit.shiftToFoldMiddle(fold: fold) - side / 2
        let right = left + side
        let visibleFold = (fold.lowerBound + fold.upperBound) / 2
        #expect(left == visibleFold - right, "edge \(left), fold \(visibleFold - right)")
        // The cover stays clear of the band.
        #expect(right < fold.lowerBound)
    }
}
#endif
