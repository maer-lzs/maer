// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// The marks on a cover stand at the top right in one order, as many as
/// fit above the corner control, and one tone draws every mark and pill.
struct CoverGlyphsTests {

    @Test("the marks stand in the one order, each once, whatever order they arrive in")
    func theStackKeepsTheOrder() {
        let all = CoverGlyphs.stack([.count, .favourite, .finished, .availability, .lock, .kind], room: .max)
        #expect(all.shown == [.kind, .lock, .availability, .finished, .favourite, .count], "\(all.shown)")
        #expect(all.hidden.isEmpty)
        let twice = CoverGlyphs.stack([.availability, .lock, .availability], room: .max)
        #expect(twice.shown == [.lock, .availability], "a mark given twice stands twice: \(twice.shown)")
    }

    @Test("lock and offline stand one below the other, the lock on top")
    func lockAndOfflineStandOneUnderTheOther() {
        let tile = CoverGlyphs.stack([.availability, .lock], room: 3)
        #expect(tile.shown == [.lock, .availability] && tile.hidden.isEmpty, "\(tile)")
    }

    @Test("what does not fit above the play button drops from the bottom and stays reported")
    func whatDoesNotFitIsHiddenFromTheBottom() {
        let split = CoverGlyphs.stack([.kind, .lock, .finished, .favourite], room: 2)
        #expect(split.shown == [.kind, .lock] && split.hidden == [.finished, .favourite], "\(split)")
        #expect(CoverGlyphs.stack([.lock], room: 0) == ([], [.lock]))
        #expect(CoverGlyphs.stack([.lock], room: -3) == ([], [.lock]), "a negative room shows a mark")
    }

    @Test("availability stays visible as long as one mark fits; the marks above it give way")
    func availabilityIsNeverTheOneHidden() {
        let one = CoverGlyphs.stack([.lock, .availability], room: 1)
        #expect(one.shown == [.availability] && one.hidden == [.lock], "a dimmed cover carries offline alone: \(one)")
        let two = CoverGlyphs.stack([.kind, .lock, .availability, .finished], room: 2)
        #expect(two.shown == [.kind, .availability] && two.hidden == [.lock, .finished], "\(two)")
        let fits = CoverGlyphs.stack([.kind, .availability, .count], room: 2)
        #expect(fits.shown == [.kind, .availability], "availability is moved although it fits: \(fits)")
        #expect(CoverGlyphs.stack([.availability], room: 0) == ([], [.availability]), "no room still shows a mark")
    }

    @Test("a cover with nothing to say about availability takes no place, the finished check stays")
    func anEmptyAvailabilityTakesNoPlace() {
        #expect(CoverAvailability.of(failed: false, downloaded: false, unavailable: false) == nil)
        #expect(CoverAvailability.of(failed: true, downloaded: true, unavailable: true) == .failed)
        #expect(CoverAvailability.of(failed: false, downloaded: true, unavailable: true) == .downloaded)
        #expect(CoverAvailability.of(failed: false, downloaded: false, unavailable: true) == .offline)
        // A finished book in a mixed row, nothing to say about availability,
        // room for two: kind and check, no empty place between them.
        let marks = CoverGlyphs.marks(hasKind: true, locked: false, availability: nil, finished: true,
                                      favourite: false, hasCount: false)
        #expect(marks == [.kind, .finished], "an empty availability takes a place: \(marks)")
        #expect(CoverGlyphs.stack(marks, room: 2).shown == [.kind, .finished], "the check is pushed out")
        #expect(CoverGlyphs.marks(hasKind: false, locked: false, availability: .offline, finished: true,
                                  favourite: false, hasCount: false) == [.availability, .finished])
        #expect(CoverGlyphs.marks(hasKind: false, locked: false, availability: nil, finished: false,
                                  favourite: false, hasCount: false).isEmpty)
        #expect(CoverGlyphs.marks(hasKind: true, locked: true, availability: .downloaded, finished: true,
                                  favourite: true, hasCount: true) == CoverGlyph.allCases,
                "a state the tile hands over stands outside the order")
    }

    /// Drawn: a stack is as high as the marks it shows, so its height says
    /// how many the room let stand.
    @Test("the marks grow up to the first accessibility size, the room is measured at that size",
          arguments: [DynamicTypeSize.large, .accessibility1, .accessibility3, .accessibility5])
    @MainActor
    func theMarksStopGrowing(type: DynamicTypeSize) {
        let side = CoverMarkSize.diameter(.tile, min(type, .accessibility1)) + 2 * CoverMarkSize.inset(.tile)
        let room = CoverGlyphs.room(coverSide: 150, glyphSide: side, cornerSide: 32)
        #expect(room < 5, "the tile holds every mark, so the case measures nothing")
        let marks = StandardCoverMarks(kind: .podcasts, lock: .premium, availability: .offline, finished: true,
                                       favourite: true, coverSide: 150, cornerSide: 32)
        let drawn = CoverMarkSizeTests.size(marks, type)
        #expect(abs(drawn.height - CGFloat(room) * side) <= 1, "\(drawn.height) pt for \(room) marks of \(side) at \(type)")
        let free = CoverMarkSizeTests.size(StandardCoverMarks(kind: .podcasts, lock: .premium, coverSide: nil), type)
        #expect(abs(free.height - 2 * side) <= 1, "an unmeasured cover hides a mark or grows past the limit")
    }

    /// Black at 0.55 over the ground, white at 0.22 over that.
    @Test("the disc and the capsule of a mark draw the tone over the dark shade, on a white and on a black cover",
          arguments: [(Color.white, 146), (Color.black, 56)])
    @MainActor
    func theToneLiesOverTheShade(cover: Color, grey: Int) throws {
        let marks = [AnyView(Color.clear.frame(width: 40, height: 40).glyphDisc()),
                     AnyView(Color.clear.frame(width: 40, height: 40).glyphCapsule())]
        for mark in marks {
            let middle = try DrawnSurface.pixels(mark.background(cover))[20, 20]
            #expect(abs(middle.red - grey) <= 3 && middle.spread <= 2, "\(middle)")
        }
    }

    @Test("the room: tile minus corner, divided by the height of a mark; unmeasured hides nothing")
    func theRoomAboveTheCorner() {
        #expect(CoverGlyphs.room(coverSide: 150, glyphSide: 32, cornerSide: 32) == 3)
        #expect(CoverGlyphs.room(coverSide: 150, glyphSide: 50, cornerSide: 50) == 2, "a larger text size keeps the room")
        #expect(CoverGlyphs.room(coverSide: 40, glyphSide: 32, cornerSide: 32) == 0)
        #expect(CoverGlyphs.room(coverSide: 20, glyphSide: 32, cornerSide: 32) == 0, "a cover smaller than its corner fits a mark")
        #expect(CoverGlyphs.room(coverSide: nil, glyphSide: 32, cornerSide: 32) == .max, "an unmeasured cover hides a mark")
        #expect(CoverGlyphs.room(coverSide: .nan, glyphSide: 32, cornerSide: 32) == 0)
        #expect(CoverGlyphs.room(coverSide: 150, glyphSide: 0, cornerSide: 32) == 0, "a mark without height fits endlessly")
    }

}
#endif
