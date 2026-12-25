// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// A failed read of the stand table: the stock answered from the old keys,
/// empty after the move, and every write built its row from that and
/// overwrote the table's real one. Now a write during the failure is kept
/// and nothing goes to the table; a read that succeeds later sets the
/// stock from the table and replays the kept writes on it, in order.
@Suite(.serialized)
struct StandRereadTests {
    /// A table whose first `failing` reads fail, then answers `rows`;
    /// nil for `rows` answers no database.
    nonisolated final class FlakyTable: Sendable {
        let reads = Mutex(0)
        let failing: Int
        let rows: ListeningStore.Stock?
        init(failing: Int, rows: ListeningStore.Stock?) { self.failing = failing; self.rows = rows }
        func read() throws -> ListeningStore.Stock? {
            let n = reads.withLock { $0 += 1; return $0 }
            if n <= failing { throw CocoaError(.fileReadUnknown) }
            return rows
        }
    }

    nonisolated final class Heard: Sendable {
        let wrote = Mutex<[String]>([])
    }

    static func setUp(_ table: FlakyTable) -> (UserDefaults, String, Heard) {
        let name = "stand-reread-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.set(true, forKey: ListeningStore.movedKey)
        ListeningStore.installTable(for: defaults) { try table.read() }
        let heard = Heard()
        ListeningStore.listen(to: defaults, .init(
            wrote: { id, _ in heard.wrote.withLock { $0.append(id) } },
            wroteFlushed: { _, _ in },
            replaces: { _ in true }))
        return (defaults, name, heard)
    }

    static func tearDown(_ defaults: UserDefaults, _ name: String) {
        ListeningStore.listen(to: defaults, nil)
        defaults.removePersistentDomain(forName: name)
    }

    static let tableRows = ListeningStore.Stock(backups: ["rss:x": [500, 1_000, 3_600]])

    @Test("two writes during a failed read go nowhere, the read that succeeds keeps the table and replays both")
    func twoWritesThenTheReread() {
        let table = FlakyTable(failing: 3, rows: Self.tableRows)
        let (defaults, name, heard) = Self.setUp(table)
        defer { Self.tearDown(defaults, name) }
        #expect(ListeningStore.readFailed(in: defaults), "the precondition: the first read failed")
        ListeningStore.store("rss:y", entry: [50, 2_000], in: defaults)
        ListeningStore.store("rss:z", entry: [70, 2_100], in: defaults)
        #expect(!heard.wrote.withLock { $0 }.contains("rss:x"), "the table's own title was written from the empty stock")
        #expect(ListeningStore.heldWriteCount(in: defaults) == 2)
        heard.wrote.withLock { $0 = [] }
        #expect(ListeningStore.readAgainAfterFailure(in: defaults))
        #expect(ListeningStore.backup("rss:x", in: defaults)?.first == 500, "the table's stand was lost")
        #expect(ListeningStore.backup("rss:y", in: defaults)?.first == 50)
        #expect(ListeningStore.backup("rss:z", in: defaults)?.first == 70)
        #expect(heard.wrote.withLock { $0 } == ["rss:y", "rss:z"], "the replay announces the kept writes, in order")
        #expect(!ListeningStore.readFailed(in: defaults))
    }

    @Test("a started form during the failure keeps the table's position after the reread")
    func aStartedFormKeepsThePosition() {
        let table = FlakyTable(failing: 2, rows: Self.tableRows)
        let (defaults, name, _) = Self.setUp(table)
        defer { Self.tearDown(defaults, name) }
        _ = ListeningStore.readFailed(in: defaults)
        ListeningStore.noteStartedForm("rss:x", form: .work, atMs: 9_000, in: defaults)
        #expect(ListeningStore.readAgainAfterFailure(in: defaults))
        #expect(ListeningStore.backup("rss:x", in: defaults)?.first == 500, "the started form overwrote the position with 0")
        #expect(ListeningStore.startedForm("rss:x", in: defaults) == .work)
    }

    @Test("two writes on one title are replayed in their order")
    func twoWritesOnOneTitleInOrder() {
        let table = FlakyTable(failing: 3, rows: Self.tableRows)
        let (defaults, name, _) = Self.setUp(table)
        defer { Self.tearDown(defaults, name) }
        _ = ListeningStore.readFailed(in: defaults)
        ListeningStore.record("rss:x", position: 600, duration: 3_600, atMs: 2_000, in: defaults)
        ListeningStore.record("rss:x", position: 700, duration: 3_600, atMs: 3_000, in: defaults)
        #expect(ListeningStore.readAgainAfterFailure(in: defaults))
        #expect(ListeningStore.backup("rss:x", in: defaults)?.first == 700)
    }

    @Test("a read that keeps failing sends nothing built from the empty stock, and counts the kept writes")
    func aLastingFailureWritesNothingFromEmpty() {
        let table = FlakyTable(failing: .max, rows: Self.tableRows)
        let (defaults, name, heard) = Self.setUp(table)
        defer { Self.tearDown(defaults, name) }
        _ = ListeningStore.readFailed(in: defaults)
        ListeningStore.noteStartedForm("rss:x", form: .work, atMs: 9_000, in: defaults)
        ListeningStore.move(from: "rss:x", to: "rss:x2", in: defaults)
        #expect(!ListeningStore.readAgainAfterFailure(in: defaults))
        #expect(heard.wrote.withLock { $0 }.isEmpty, "a started form or a move from the empty stock reached the table")
        #expect(ListeningStore.heldWriteCount(in: defaults) == 2)
    }

    @Test("no database after the move counts as a failed read")
    func noDatabaseAfterTheMoveIsAFailure() {
        let table = FlakyTable(failing: 0, rows: nil)
        let (defaults, name, _) = Self.setUp(table)
        defer { Self.tearDown(defaults, name) }
        #expect(ListeningStore.readFailed(in: defaults))
    }

    @Test("a merge during the failure decides nothing and writes nothing")
    func aMergeDuringTheFailureWritesNothing() {
        let table = FlakyTable(failing: .max, rows: Self.tableRows)
        let (defaults, name, heard) = Self.setUp(table)
        defer { Self.tearDown(defaults, name) }
        _ = ListeningStore.readFailed(in: defaults)
        let merged = ListeningStore.merge("rss:x", epoch: nil, in: defaults) { _ in [1, 9_000] }
        #expect(merged == nil)
        #expect(heard.wrote.withLock { $0 }.isEmpty)
    }

    /// A removal over the empty stock found nothing, and the reread brought
    /// the deleted title's stand back.
    @Test("a title deleted during the failure stays deleted after the reread, by the person and by the cleanup", arguments: [true, false])
    func aDeletionDuringTheFailureHolds(byThePerson: Bool) {
        let table = FlakyTable(failing: 3, rows: ListeningStore.Stock(backups: ["rss:x": [500, 1_000, 3_600], "rss:y": [50, 2_000, 3_600]]))
        let (defaults, name, heard) = Self.setUp(table)
        defer { Self.tearDown(defaults, name) }
        #expect(ListeningStore.readFailed(in: defaults), "the precondition: the first read failed")
        ListeningStore.store("rss:x", entry: [510, 3_000, 3_600], in: defaults)
        if byThePerson {
            ListeningStore.forgetUserDeleted("rss:x", in: defaults)
        } else {
            ListeningStore.forgetBackups(where: { $0 == "rss:x" }, in: defaults)
        }
        #expect(ListeningStore.heldWriteCount(in: defaults) == 2, "the removal was not kept for the table")
        heard.wrote.withLock { $0 = [] }
        #expect(ListeningStore.readAgainAfterFailure(in: defaults))
        #expect(ListeningStore.backup("rss:x", in: defaults) == nil, "the deleted title's stand is back")
        #expect(ListeningStore.backup("rss:y", in: defaults)?.first == 50, "another title went with it")
        #expect(heard.wrote.withLock { $0 }.last == "rss:x", "the row of the deleted title does not hear of it")
    }
}
#endif
