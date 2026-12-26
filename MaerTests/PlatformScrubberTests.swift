// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// The player's progress bar is one drawn form on every device: no
/// thumb, no chapter ticks, it grows while held, and its arithmetic
/// lives in `ScrubberMath`.
struct PlatformScrubberTests {
    /// Drawn at 300 points by the renderer: a thumb would make some column
    /// taller than the bar, a tick would change its brightness once more.
    @Test("the drawn bar has one thickness from end to end and one change, from played to unplayed", arguments: [0.25, 0.5, 0.8])
    @MainActor
    func theBarHasNoThumbAndNoTicks(played: Double) throws {
        let bar = PlatformScrubber(value: .constant(played * 120), range: 0...120, onEditingChanged: { _ in }, onCancelled: {})
            .frame(width: 300)
        let drawn = try DrawnPixels(bar, scale: 2)
        try #require(drawn.width == 600)
        // The round ends are left out, ten points at each side.
        let inner = 20..<(drawn.width - 20)
        let thickness = Set(inner.map { drawn.drawnRows(x: $0) })
        let rest = Int(PlatformScrubber.height(held: false) * 2)
        #expect(thickness.allSatisfy { abs($0 - rest) <= 1 }, "the bar is not one thickness: \(thickness.sorted())")
        let middle = inner.map { drawn.alpha(x: $0, y: drawn.height / 2) }
        let bright = middle.map { $0 > 0.6 }
        let changes = zip(bright, bright.dropFirst()).filter { $0 != $1 }.count
        #expect(changes == 1, "the bar changes \(changes) times between played and unplayed")
        #expect(bright.first == true && bright.last == false, "the played part is not the bright one")
        let edge = bright.firstIndex(of: false).map { Double($0 + 20) / 600 } ?? 1
        #expect(abs(edge - played) < 0.03, "the bright part ends at \(edge), not at \(played)")
        // Beside the soft edge between the two parts there are two tones.
        let between = middle.filter { $0 > 0.3 && $0 < 0.8 }.count
        #expect(between <= 6, "\(between) columns are neither played nor unplayed: marks on the bar")
    }

    @Test("the bar grows while a finger holds it")
    func theBarGrowsWhileHeld() {
        #expect(PlatformScrubber.height(held: true) > PlatformScrubber.height(held: false))
    }

    // MARK: - The arithmetic, at its edges

    /// The three calculations were private members of the view, so nothing
    /// could reach them. Each one clamps and one of them divides, which is
    /// the half of this control that can actually be wrong.
    @Test("the calculation holds its edges")
    func theArithmeticHoldsItsEdges() {
        let track = 0.0...120.0
        #expect(ScrubberMath.fraction(of: 60, in: track) == 0.5)
        #expect(ScrubberMath.fraction(of: -10, in: track) == 0, "vor dem Anfang ist der Anfang")
        #expect(ScrubberMath.fraction(of: 999, in: track) == 1, "hinter dem Ende ist das Ende")
    }

    /// A track of no length. It arises before a duration is known, and the
    /// answer must be a number: a division here would put a NaN into a frame
    /// width and take the layout with it.
    ///
    /// **The value sits AT the bound, and that is the whole case.** The first
    /// version of this witness asked for 5 on a track of 7 to 7, which
    /// divides to minus infinity, and the clamp below catches that and
    /// answers 0. So the case passed with the guard removed, and it was the
    /// red probe that said so. Only a value ON the bound divides zero by
    /// zero, and NaN walks straight through `min` and `max` in Swift,
    /// because every comparison with it is false.
    @Test("a track without length does not divide")
    func anEmptyTrackDoesNotDivide() {
        #expect(ScrubberMath.fraction(of: 7, in: 7.0...7.0).isNaN == false,
                "0 durch 0 ist NaN, und NaN geht durch jede Klemmung hindurch")
        #expect(ScrubberMath.fraction(of: 7, in: 7.0...7.0) == 0)
        #expect(ScrubberMath.fraction(of: 5, in: 7.0...7.0) == 0, "auch davor")
    }

    /// The guard that used to live at the CALL SITE, as the caller's
    /// `max(geo.size.width, 1)`. A safeguard kept by whoever calls is a claim
    /// about every future caller; this case is what makes it a property of
    /// the calculation instead.
    @Test("a width of zero is caught here, not at the caller")
    func zeroWidthIsCaughtHereAndNotByTheCaller() {
        let track = 10.0...70.0
        #expect(ScrubberMath.value(atX: 5, width: 0, in: track) == 10)
        #expect(ScrubberMath.value(atX: 5, width: 0, in: track).isNaN == false)
        #expect(ScrubberMath.value(atX: 50, width: 100, in: track) == 40)
        #expect(ScrubberMath.value(atX: -20, width: 100, in: track) == 10, "links vom Anfang")
        #expect(ScrubberMath.value(atX: 500, width: 100, in: track) == 70, "rechts vom Ende")
    }

    /// The adjustable action is how somebody moves this control without
    /// seeing it, so its step has to arrive somewhere and to stop at both
    /// ends.
    @Test("a step arrives and does not run past either end")
    func aStepArrivesAndStopsAtBothEnds() {
        let track = 0.0...200.0
        #expect(ScrubberMath.step(in: track) == 10)
        #expect(ScrubberMath.stepped(from: 100, in: track, increasing: true) == 110)
        #expect(ScrubberMath.stepped(from: 100, in: track, increasing: false) == 90)
        #expect(ScrubberMath.stepped(from: 195, in: track, increasing: true) == 200)
        #expect(ScrubberMath.stepped(from: 5, in: track, increasing: false) == 0)
    }

    /// On a short track a twentieth is a fraction of a second, and a control
    /// that moves by that feels dead to somebody stepping through it.
    @Test("on a short track a step is at least one second")
    func onAShortTrackAStepIsAtLeastASecond() {
        #expect(ScrubberMath.step(in: 0.0...10.0) == 1)
        #expect(ScrubberMath.stepped(from: 0, in: 0.0...10.0, increasing: true) == 1)
    }
}
#endif
