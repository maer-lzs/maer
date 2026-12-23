// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The held hand-over of a log that follows the account is one shape
/// (`HandOverHold`): the listen log and the notice log take it, and a new
/// log (the listening history) takes it too instead of a third copy.
struct HandOverHoldTests {
    @Test("a held hand-over keeps what arrives in the meantime and gives it out only to the account under which it arose, in order")
    func aHeldHandOverKeepsAndReleasesInOrder() {
        var hold = HandOverHold<String>()
        #expect(!hold.isHeld)
        let keptWithoutHold = hold.keep("now")
        #expect(!keptWithoutHold, "without a hold an entry waits for nothing")
        #expect(hold.waiting.isEmpty)

        hold.hold(scope: "B", previous: "A")
        #expect(hold.isHeld)
        #expect(hold.target?.scope == "B" && hold.target?.previous == "A")
        let keptFirst = hold.keep("b1")
        let keptSecond = hold.keep("b2")
        #expect(keptFirst && keptSecond)
        // A second failed try holds for the newer target; what came before
        // stays B's, what comes now is C's.
        hold.hold(scope: "C", previous: "A")
        #expect(hold.target?.scope == "C")
        _ = hold.keep("c1")
        #expect(hold.waiting.map(\.scope) == ["B", "B", "C"])

        // The hand-over to C gives out C's entries only; B's wait on.
        let toC = hold.handedOver(to: "C")
        #expect(toC.released == ["c1"], "what B heard came out for C: \(toC.released)")
        #expect(toC.stillWaiting == 2)
        #expect(!hold.isHeld)
        // Without a hold a new entry waits for nothing, B's still wait.
        let keptAfterC = hold.keep("now")
        #expect(!keptAfterC)
        // The hand-over to B gives out B's, in order, once.
        let toB = hold.handedOver(to: "B")
        #expect(toB.released == ["b1", "b2"], "B's waiting entries come back out of order or lost")
        #expect(toB.stillWaiting == 0)
        let twice = hold.handedOver(to: "B")
        #expect(twice.released.isEmpty, "a hand-over gives an entry twice")
    }
}
#endif
