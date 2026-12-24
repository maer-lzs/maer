// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What counts as heard since another device's place could not be reached.
/// The clock is handed in.
struct MissedPlaceTests {
    /// A place missed while the player stood at 100, at the clock's 1000.
    private static func missed() -> MissedPlace {
        var place = MissedPlace(SyncRules.DeviceStand(position: 30, atMs: 5_000))
        place.clock(at: 100, now: 1_000, rate: 1, sounds: false)
        return place
    }

    @Test("every second the title plays on counts")
    func secondsCount() {
        var place = Self.missed()
        for second in 1...59 { place.clock(at: 100 + Double(second), now: 1_000 + Double(second), rate: 1, sounds: true) }
        #expect(place.heard == 59)
    }

    @Test("a leap of ten minutes counts no more than the clock went on")
    func aLeap() {
        var place = Self.missed()
        place.clock(at: 700, now: 1_001, rate: 1, sounds: true)
        #expect(place.heard == 1)
    }

    @Test("a jump after a long pause counts nothing, and what was heard before the pause stays")
    func aJumpInAPause() {
        var place = Self.missed()
        for second in 1...30 { place.clock(at: 100 + Double(second), now: 1_000 + Double(second), rate: 1, sounds: true) }
        place.moved(to: 730)
        place.clock(at: 731, now: 1_631, rate: 1, sounds: true)
        #expect(place.heard == 31)
    }

    @Test("a wait for the network and a place that moves while nothing sounds count nothing")
    func aWait() {
        var place = Self.missed()
        place.clock(at: 100, now: 1_300, rate: 1, sounds: true)
        place.clock(at: 160, now: 1_360, rate: 1, sounds: false)
        place.clock(at: 40, now: 1_361, rate: 1, sounds: true)
        #expect(place.heard == 0)
        place.clock(at: 41, now: 1_362, rate: 1, sounds: true)
        #expect(place.heard == 1)
    }

    @Test("at double speed a minute heard is two minutes of the title")
    func atDoubleSpeed() {
        var place = Self.missed()
        for second in 1...60 { place.clock(at: 100 + 2 * Double(second), now: 1_000 + Double(second), rate: 2, sounds: true) }
        #expect(place.heard == 60)
    }

    @Test("a stand that goes over an entry leaves the queue for the server, however far that one lies ahead; any other entry decides as ever")
    func theQueueSendsIt() {
        func fate(entryMs: Double, at place: Double = 630, finished: Bool = false, over: SyncRules.DeviceStand?) -> SyncRules.QueuedFate {
            SyncRules.queuedFate(queuedTime: 80, queuedIsFinished: false, duration: 1_200,
                                 server: BookProgress(fraction: 0.5, isFinished: finished, lastUpdate: entryMs, currentTime: place),
                                 queuedAtMs: 9_000, goesOver: over)
        }
        let dated = SyncRules.DeviceStand(position: 630, atMs: 5_000)
        #expect(fate(entryMs: 5_000, over: dated) == .send)
        #expect(fate(entryMs: 5_000, over: nil) == .drop)
        #expect(fate(entryMs: 6_000, over: dated) == .drop, "a later entry")
        #expect(fate(entryMs: 5_000, at: 700, over: dated) == .drop, "a server that does not renew the moment")
        let undated = SyncRules.DeviceStand(position: 630, atMs: 0)
        #expect(fate(entryMs: 0, over: undated) == .send)
        #expect(fate(entryMs: 0, at: 700, over: undated) == .drop, "another place without a moment")
        #expect(fate(entryMs: 0, finished: true, over: undated) == .drop, "finished elsewhere")
    }
}
#endif
