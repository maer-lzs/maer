// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// CarPlay waited for the covers of a grid, a list's mosaic and the shows
/// one after another before it laid the template; they load side by side
/// now and keep their order.
struct InOrderLoadsTests {
    /// Holds every load until `together` of them stand side by side, so a
    /// case needs no clock: loads that run one after another never meet.
    actor Meeting {
        private let together: Int
        private var now = 0
        private(set) var most = 0
        private(set) var ended: [Int] = []
        init(_ together: Int) { self.together = together }
        func enter() { now += 1; most = max(most, now) }
        var met: Bool { most >= together }
        func leave(_ key: Int) { now -= 1; ended.append(key) }
        func hasEnded(_ keys: [Int]) -> Bool { keys.allSatisfy(ended.contains) }
    }

    @Test("the loads run side by side and answer in the order of the keys, not of their ends")
    func theLoadsRunSideBySide() async {
        let meeting = Meeting(3)
        let answers = await InOrderLoads.all([3, 1, 2]) { key -> Int in
            await meeting.enter()
            await eventually("three loads run at once") { await meeting.met }
            // The first key ends last.
            await eventually("the smaller keys ended") { await meeting.hasEnded(Array(1..<key)) }
            await meeting.leave(key)
            return key * 10
        }
        #expect(answers == [30, 10, 20], "the order of the keys")
        #expect(await meeting.ended == [1, 2, 3], "the case proves no order: the loads ended in the order of the keys")
    }

    @Test("with a cap of eight, twenty loads run eight at once and never more, all load, in the order of the keys")
    func atMostEightAtOnce() async {
        let meeting = Meeting(8)
        let keys = Array(0..<20)
        let answers = await InOrderLoads.all(keys, atMost: 8) { key -> Int in
            await meeting.enter()
            await eventually("eight loads run at once") { await meeting.met }
            await meeting.leave(key)
            return key
        }
        #expect(answers == keys, "not every key loaded in its order: \(answers)")
        #expect(await meeting.most == 8)
    }

    @Test("a load that gives nothing leaves the others in their places")
    func aMissingLoadKeepsTheOrder() async {
        let answers = await InOrderLoads.all(Array(0..<10), atMost: 8) { key -> Int? in key == 4 ? nil : key }
        #expect(answers.count == 10, "a load fell out of the row")
        #expect(answers.compactMap { $0 } == [0, 1, 2, 3, 5, 6, 7, 8, 9])
    }
}
#endif
