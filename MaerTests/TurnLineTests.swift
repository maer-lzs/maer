// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The line of the stream planner and of the sizing gate is one value
/// type, `TurnLine`: counted places, the waiting in the order they came,
/// a jump by key, a waiter that gives up, and the line let go at a stop.
struct TurnLineTests {
    @Test("neither the planner nor the gate keeps a line of its own", .needsTheSources)
    func oneLine() throws {
        let planner = SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/StreamPlanner.swift")))
        let gate = SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/SizingGate.swift")))
        #expect(!planner.contains("private var turns:"), "the planner keeps its own line")
        #expect(!gate.contains("private var waiting:"), "the gate keeps its own line")
    }

    @Test("places: at most the width, the waiting in the order they came, a freed place handed over")
    func thePlaces() {
        var line = TurnLine<Int, String>(width: 2)
        let first = line.take(), second = line.take(), third = line.take()
        #expect(first && second)
        #expect(!third, "a third took a place past the width")
        line.wait(1, "one")
        line.wait(2, "two")
        let newcomer = line.take()
        #expect(!newcomer, "a newcomer took a place while others wait")
        let next = line.leave()
        #expect(next == "one", "the first to wait is not the first served")
        #expect(line.running == 2, "a handed over place was freed")
        let after = line.leave()
        #expect(after == "two")
        let free1 = line.leave(), free2 = line.leave()
        #expect(free1 == nil && free2 == nil)
        #expect(line.running == 0 && line.waitingCount == 0)
    }

    @Test("a jump takes a place beside the running, a give-up leaves without one, a forced take goes past the width")
    func jumpGiveUpForce() {
        var line = TurnLine<Int, String>(width: 1)
        _ = line.take()
        line.wait(1, "one")
        line.wait(2, "two")
        let jumped = line.jump(2)
        #expect(jumped == "two")
        #expect(line.running == 2, "a jump took no place")
        let gaveUp = line.giveUp(1)
        #expect(gaveUp == "one")
        #expect(line.running == 2 && line.waitingCount == 0, "a give-up took or freed a place")
        let forced = line.take(force: true)
        #expect(forced, "a plan wanted now waited")
        #expect(line.running == 3)
    }

    @Test("every waiter comes back exactly once: by a freed place, a jump, a give-up and the drain at a stop")
    func everyWaiterOnce() {
        var line = TurnLine<Int, Int>(width: 1)
        _ = line.take()
        for token in 1...6 { line.wait(token, token) }
        var back: [Int] = []
        if let token = line.jump(3) { back.append(token) }
        if let token = line.giveUp(4) { back.append(token) }
        if let token = line.leave() { back.append(token) }
        back += line.drain()
        // Asked again, nothing comes back a second time.
        if let token = line.jump(3) { back.append(token) }
        if let token = line.giveUp(5) { back.append(token) }
        back += line.drain()
        #expect(back.sorted() == [1, 2, 3, 4, 5, 6], "a waiter came back twice or never: \(back)")
        #expect(line.waitingCount == 0)
    }
}
#endif
