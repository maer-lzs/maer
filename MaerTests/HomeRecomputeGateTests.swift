// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A switch to Start computes its rows only when something changed or the
/// last computation is a minute old (measured on a device: every switch
/// computed, 846 ms each).
struct HomeRecomputeGateTests {
    /// Start's `.task(id:)` as SwiftUI runs it: once when it appears and
    /// again at every new id. Each step is (shown, content, seconds since
    /// the first step); the answer is the contents that were computed.
    static func run(_ steps: [(shown: Bool, content: String, at: TimeInterval)]) -> [String] {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var key: String?
        var last: (content: String, at: Date)?
        var computed: [String] = []
        for step in steps {
            let now = start.addingTimeInterval(step.at)
            let next = HomeRecomputeGate.taskKey(isActive: step.shown, content: step.content)
            guard next != key else { continue }
            key = next
            guard HomeRecomputeGate.shouldCompute(isActive: step.shown, content: step.content,
                                                  lastComputed: last, now: now) else { continue }
            computed.append(step.content)
            last = (step.content, now)
        }
        return computed
    }

    @Test("a change while Start is hidden computes at the next switch to Start")
    func aChangeWhileHiddenComputesAtTheNextSwitch() {
        let computed = Self.run([(true, "A", 0), (false, "A", 2), (false, "B", 4), (true, "B", 6)])
        #expect(computed == ["A", "B"], "\(computed)")
    }

    @Test("ten switches without a change within a minute compute once")
    func tenSwitchesWithoutAChangeComputeOnce() {
        var steps: [(shown: Bool, content: String, at: TimeInterval)] = []
        for i in 0..<10 {
            steps.append((true, "A", Double(i) * 5))
            steps.append((false, "A", Double(i) * 5 + 2))
        }
        #expect(Self.run(steps) == ["A"])
    }

    @Test("hidden never computes, the first appearance does")
    func hiddenNeverComputes() {
        #expect(Self.run([(false, "A", 0), (false, "B", 1)]).isEmpty)
        #expect(Self.run([(false, "A", 0), (true, "A", 1)]) == ["A"])
    }

    @Test("a switch without a change after a minute computes again, for what no token sees")
    func aSwitchAfterAMinuteComputesAgain() {
        #expect(Self.run([(true, "A", 0), (false, "A", 30), (true, "A", 60)]) == ["A", "A"])
        #expect(Self.run([(true, "A", 0), (false, "A", 30), (true, "A", 59)]) == ["A"])
    }
}
#endif
