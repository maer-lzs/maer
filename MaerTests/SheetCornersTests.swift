// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import SwiftUI
@testable import Maer

/// The full player's ground reaches every corner of the display at rest.
/// The glass sheet keeps one constant radius, so on a display with square
/// corners (the hinge side of a foldable, an iPad) the library shone through
/// beside the rounding. `SheetCorners` fills exactly that.
struct SheetCornersTests {
    private let rect = CGRect(x: 0, y: 0, width: 400, height: 800)

    /// Whether the even-odd fill covers a point, asked of Core Graphics.
    /// SwiftUI's `Path.contains(_:eoFill:)` answers points inside the sheet
    /// as covered on iOS 18 while the drawn fill leaves them empty there too;
    /// the Core Graphics rule matches the drawing on every system.
    private func covers(_ path: Path, _ point: CGPoint) -> Bool {
        path.cgPath.contains(point, using: .evenOdd)
    }

    @Test("the shape covers the four corners outside the rounding and nothing inside")
    func coversOnlyTheOpenCorners() {
        let path = SheetCorners(radius: 28).path(in: rect)
        for corner in [CGPoint(x: 1, y: 1), CGPoint(x: 399, y: 1), CGPoint(x: 1, y: 799), CGPoint(x: 399, y: 799)] {
            #expect(covers(path, corner), "corner \(corner) stays open")
        }
        for inside in [CGPoint(x: 200, y: 400), CGPoint(x: 30, y: 400), CGPoint(x: 200, y: 30), CGPoint(x: 28, y: 28)] {
            #expect(!covers(path, inside), "\(inside) lies inside the sheet")
        }
    }

    @Test("without a radius there is nothing to fill")
    func zeroRadiusFillsNothing() {
        let path = SheetCorners(radius: 0).path(in: rect)
        #expect(!covers(path, CGPoint(x: 1, y: 1)))
        #expect(!covers(path, CGPoint(x: 200, y: 400)))
    }

    @Test("full at rest, gone a short way into the drag")
    func fadesWithTheDrag() {
        #expect(SheetCorners.opacity(dragProgress: SheetCorners.restReveal) == 1)
        #expect(SheetCorners.opacity(dragProgress: 0) == 1)
        let half = SheetCorners.opacity(dragProgress: SheetCorners.restReveal + SheetCorners.fadeSpan / 2)
        #expect(abs(half - 0.5) < 0.0001)
        #expect(SheetCorners.opacity(dragProgress: SheetCorners.restReveal + SheetCorners.fadeSpan) == 0)
        #expect(SheetCorners.opacity(dragProgress: 1) == 0)
    }

    /// The overlay hands this reveal to the ground: resting it shows the
    /// corners filled, and a pull past the threshold reveals everything.
    @Test("the sheet rests with filled corners and reveals all at the end of the pull")
    func theRevealBeginsWhereTheCornersAreFull() {
        #expect(SheetCorners.reveal(progress: 0) == SheetCorners.restReveal)
        #expect(SheetCorners.opacity(dragProgress: SheetCorners.reveal(progress: 0)) == 1, "an open corner at rest")
        #expect(SheetCorners.reveal(progress: 1) == 1)
        #expect(SheetCorners.opacity(dragProgress: SheetCorners.reveal(progress: 1)) == 0)
        let steps = stride(from: CGFloat(0), through: 1, by: 0.1).map { SheetCorners.reveal(progress: $0) }
        #expect(steps == steps.sorted(), "the sheet comes back during a pull")
    }
}
#endif
