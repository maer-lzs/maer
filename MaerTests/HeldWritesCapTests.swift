// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// While the table of the stands does not read, every write was kept, and
/// the player records every five seconds: a lasting failure held one more
/// write and wrote one more line per tick, without end. A tick or a flush
/// of a title replaces the one kept before it, as long as nothing else
/// touched that title in between; the replay gives the same stand.
@Suite(.serialized)
struct HeldWritesCapTests {
    typealias Mark = HeldWrites.Mark

    @Test("the rule: a tick or a flush replaces the last one of its title and kind, unless another write of that title stands between")
    func theRule() {
        let recA = Mark(kind: .record, titles: ["A"])
        let recB = Mark(kind: .record, titles: ["B"])
        let flushA = Mark(kind: .flushed, titles: ["A"])
        let moveAB = Mark(kind: .other, titles: ["A", "B"])
        let storeA = Mark(kind: .other, titles: ["A"])
        #expect(HeldWrites.replaced(by: recA, in: [recA]) == 0)
        #expect(HeldWrites.replaced(by: recA, in: [recA, flushA]) == 0, "a flush between two ticks breaks nothing")
        #expect(HeldWrites.replaced(by: flushA, in: [flushA, recA]) == 0)
        #expect(HeldWrites.replaced(by: recA, in: [recA, recB]) == 0, "another title between breaks nothing")
        #expect(HeldWrites.replaced(by: recA, in: [recA, storeA]) == nil, "a store of the title stands between")
        #expect(HeldWrites.replaced(by: recB, in: [recB, moveAB]) == nil, "a move to the title stands between")
        #expect(HeldWrites.replaced(by: storeA, in: [storeA]) == nil, "only ticks and flushes are replaced")
        #expect(HeldWrites.replaced(by: flushA, in: [recA]) == nil)
        #expect(HeldWrites.replaced(by: recA, in: []) == nil)
    }

    /// A tick every five seconds with a flush after every tenth, as the
    /// player and the sync write them.
    static func listen(_ title: String, ticks: Int, in defaults: UserDefaults) {
        for tick in 1...ticks {
            let at = Double(10_000 + tick * 5_000)
            ListeningStore.record(title, position: Double(600 + tick * 5), duration: 3_600, atMs: at, in: defaults)
            if tick % 10 == 0 {
                ListeningStore.noteFlushed(title, position: Double(600 + tick * 5), atMs: at + 1, in: defaults)
            }
        }
    }

    @Test("100 ticks with flushes during a lasting failure hold at most two writes of the title, and the replay gives the stand of an unbroken table")
    func aHundredTicksStayBounded() {
        let table = StandRereadTests.FlakyTable(failing: 111, rows: StandRereadTests.tableRows)
        let (defaults, name, _) = StandRereadTests.setUp(table)
        defer { StandRereadTests.tearDown(defaults, name) }
        #expect(ListeningStore.readFailed(in: defaults), "the precondition: the first read failed")
        Self.listen("rss:x", ticks: 100, in: defaults)
        #expect(ListeningStore.heldWriteCount(in: defaults) <= 2, "the kept writes grow with the ticks")
        #expect(ListeningStore.readAgainAfterFailure(in: defaults))

        let whole = StandRereadTests.FlakyTable(failing: 0, rows: StandRereadTests.tableRows)
        let (straight, straightName, _) = StandRereadTests.setUp(whole)
        defer { StandRereadTests.tearDown(straight, straightName) }
        #expect(!ListeningStore.readFailed(in: straight))
        Self.listen("rss:x", ticks: 100, in: straight)
        #expect(ListeningStore.backup("rss:x", in: defaults) == ListeningStore.backup("rss:x", in: straight))
        #expect(ListeningStore.flushed("rss:x", in: defaults) == ListeningStore.flushed("rss:x", in: straight))
    }

    @Test("a move between two ticks keeps all three, and the replay follows their order")
    func aMoveBetweenKeepsTheOrder() {
        let table = StandRereadTests.FlakyTable(failing: 4, rows: StandRereadTests.tableRows)
        let (defaults, name, _) = StandRereadTests.setUp(table)
        defer { StandRereadTests.tearDown(defaults, name) }
        _ = ListeningStore.readFailed(in: defaults)
        ListeningStore.record("rss:x", position: 600, duration: 3_600, atMs: 2_000, in: defaults)
        ListeningStore.move(from: "rss:x", to: "rss:x2", in: defaults)
        ListeningStore.record("rss:x", position: 40, duration: 3_600, atMs: 3_000, in: defaults)
        #expect(ListeningStore.heldWriteCount(in: defaults) == 3)
        #expect(ListeningStore.readAgainAfterFailure(in: defaults))
        #expect(ListeningStore.backup("rss:x2", in: defaults)?.first == 600, "the tick before the move went with it")
        #expect(ListeningStore.backup("rss:x", in: defaults)?.first == 40)
    }

    @Test("the line of a kept write comes only when the count grew", .needsTheSources)
    func theLineOnlyWhenItGrew() throws {
        let store = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Models/ListeningStore.swift"))
        #expect(store.contains("if grew { Logger.library.notice(\"STAND write kept after a failed read, kept=\\(count)\") }"))
    }
}
#endif
