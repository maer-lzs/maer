// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// Every detail page with a cover builds its head through the one
/// `DetailHeader`: cover, title, lines and controls on the centre axis,
/// the facts from the leading edge.
struct DetailHeaderTests {
    /// Drawn: the cover red on the centre axis, the facts blue at the
    /// leading edge, the controls green on the axis.
    @Test("the head stands centered, the facts read from the leading edge")
    @MainActor
    func theHeadIsCentredAndTheFactsLead() throws {
        let head = DetailHeader(title: "T") { _ in Color.red.frame(width: 40, height: 40) } lines: {
            Color.yellow.frame(width: 40, height: 10)
        } facts: {
            Color.blue.frame(width: 40, height: 40)
        } actions: {
            Color.green.frame(width: 40, height: 40)
        }
        let drawn = try DrawnSurface.pixels(head.frame(width: 300).background(Color.white))
        /// The columns of the picture that hold a colour.
        func span(_ holds: (DrawnSurface.Pixels.Colour) -> Bool) throws -> ClosedRange<Int> {
            let columns = (0..<drawn.width).filter { x in (0..<drawn.height).contains { holds(drawn[x, $0]) } }
            return try #require(columns.first)...(try #require(columns.last))
        }
        let cover = try span { $0.red > 200 && $0.green < 100 && $0.blue < 110 }
        let line = try span { $0.red > 200 && $0.green > 150 && $0.blue < 80 }
        let facts = try span { $0.blue > 200 && $0.red < 100 }
        let actions = try span { $0.green > 150 && $0.red < 120 && $0.blue < 150 }
        for (name, part) in [("cover", cover), ("line", line), ("actions", actions)] {
            #expect(abs(part.lowerBound + part.upperBound - 299) <= 2, "the \(name) stands at \(part)")
        }
        #expect(facts.lowerBound == 0, "the facts begin at \(facts.lowerBound)")
    }

    /// Drawn on white: the heart is red, the arrow grey, the ring there.
    @Test("the head draws each of its states, and nothing where there is none")
    @MainActor
    func theHeadDrawsItsStates() throws {
        func drawn(_ states: DetailStates) throws -> DrawnSurface.Pixels {
            try DrawnSurface.pixels(states.frame(width: 80, height: 40).background(Color.white))
        }
        func ink(_ states: DetailStates) throws -> [DrawnSurface.Pixels.Colour] {
            try drawn(states).all.filter { min($0.red, $0.green, $0.blue) < 220 }
        }
        let (heart, stored, loading) = try (ink(DetailStates(favorite: true)), ink(DetailStates(download: .stored)), ink(DetailStates(download: .loading(0.5))))
        #expect(heart.contains { $0.red > 200 && $0.green < 100 }, "the favorite is no red heart")
        #expect(!stored.isEmpty && stored.allSatisfy { $0.spread < 30 }, "a stored title shows no grey arrow")
        #expect(!loading.isEmpty, "a running download shows nothing")
        let none = try ink(DetailStates())
        #expect(none.isEmpty)
    }

    /// What the head hands its cover: a side in the leading column of a wide
    /// window, none in one column, where the page keeps its own size.
    @Test("large cover only in two columns, in one column the size of the page", arguments: [
        (CGSize(width: 951, height: 678), true), (CGSize(width: 402, height: 874), false),
    ])
    @MainActor
    func theCoverGrowsOnlyInTwoColumns(window size: CGSize, wide: Bool) async {
        final class Handed { var sides: [CGFloat?] = [] }
        for listFrame in [false, true] {
            let handed = Handed()
            let head = DetailHeader(title: "T") { side in
                let _ = handed.sides.append(side)
                Color.red.frame(width: side ?? 100, height: side ?? 100)
            } lines: { EmptyView() } actions: { EmptyView() }
            let page = listFrame
                ? AnyView(DetailListColumns { head } rows: { Text(verbatim: "row") })
                : AnyView(DetailScrollColumns(spacing: 0) { head } content: { Text(verbatim: "row") })
            await DrawnSurface.inWindow(page.environment(\.foldLine, FoldLine(windowWidth: size.width)), size: size) { window in
                if wide {
                    await eventually("the leading column hands its room") {
                        window.layoutIfNeeded()
                        return handed.sides.last.flatMap { $0 } ?? 0 > 200
                    }
                } else {
                    await eventually("the head is drawn") {
                        window.layoutIfNeeded()
                        return !handed.sides.isEmpty
                    }
                    let given = handed.sides.compactMap { $0 }
                    #expect(given.isEmpty, "one column hands a side: \(given)")
                }
            }
        }
    }
}
#endif
