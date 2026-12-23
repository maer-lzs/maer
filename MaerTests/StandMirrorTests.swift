// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// The mirror follows every write path of the stock in order, pours the
/// defaults into the table once at start, and leaves the keys where they are.
/// Serialized: the two starts of one witness follow each other on one stock.
@Suite(.serialized)
struct StandMirrorTests {
    private func suite() -> UserDefaults {
        UserDefaults(suiteName: "stand-mirror-\(UUID().uuidString)")!
    }

    private func mirror() async throws -> (StandMirror, StandStore) {
        let store = try await StandStore(connection: try SQLiteConnection(path: ":memory:"))
        return (StandMirror(store: store), store)
    }

    @Test("Every write path of the stock lands in the table, in its order")
    func everyWritePathLandsInOrder() async throws {
        let defaults = suite()
        let (mirror, store) = try await mirror()
        defer { ListeningStore.listen(to: defaults, nil) }
        mirror.start(defaults: defaults)
        let t = 1_700_000_000_000.0
        ListeningStore.record("rss:a", position: 600, duration: 3600, atMs: t, in: defaults)
        ListeningStore.store("rss:b", entry: [12, t + 1, 900], in: defaults)
        ListeningStore.noteStartedForm("abs:c", form: .work, atMs: t + 2, in: defaults)
        ListeningStore.clearBackup("rss:a", in: defaults)
        ListeningStore.move(from: "rss:b", to: "abspod:b", in: defaults)
        ListeningStore.store("local:gone", entry: [7, t + 3], in: defaults)
        ListeningStore.forgetUserDeleted("local:gone", in: defaults)
        // Another instance is not this stock: nothing of it may arrive.
        ListeningStore.store("rss:elsewhere", entry: [1, t], in: suite())
        await mirror.awaitPendingWrites()
        #expect(try await store.stand(for: "rss:a") == nil, "recorded, then cleared: the clear is the last word")
        #expect(try await store.stand(for: "rss:b") == nil, "moved away")
        #expect(try await store.stand(for: "abspod:b")?.entry == ListeningStore.backup("abspod:b", in: defaults))
        #expect(try await store.stand(for: "abs:c")?.entry == ListeningStore.backup("abs:c", in: defaults))
        #expect(try await store.stand(for: "abs:c")?.form == ProgressMark.StartedForm.work.rawValue)
        #expect(try await store.stand(for: "rss:elsewhere") == nil)
        #expect(try await store.stand(for: "local:gone") == nil, "the user deleted the item, its row goes with it")
        #expect(try await store.count() == 2)
    }

    /// The start is the normal case (Rule 9): a stock of old entries in every
    /// shape, one transaction, keys untouched, a second start writes nothing
    /// and never over a newer row.
    @Test("The start pours the old stock into the table once; the keys stay; a second start writes nothing")
    func startPoursTheStockOnceAndKeepsTheKeys() async throws {
        let defaults = suite()
        let t = 1_700_000_000_000.0
        let stock: [String: [Double]] = ["rss:two": [12, t], "abs:three": [600, t + 1, 3600],
                                         "abs:four": [30, t + 2, 0, 1], "radio:live": [5, t + 3]]
        for (id, entry) in stock { defaults.set(entry, forKey: AppStorageKeys.localPosition(id)) }
        let (first, store) = try await mirror()
        defer { ListeningStore.listen(to: defaults, nil) }
        first.start(defaults: defaults)
        await first.awaitPendingWrites()
        #expect(try await store.count() == 3, "a live stream keeps no position, the class filter of the stock applies")
        for id in ["rss:two", "abs:three", "abs:four"] {
            #expect(try await store.stand(for: id)?.entry == stock[id], "shape kept for \(id)")
            #expect(defaults.array(forKey: AppStorageKeys.localPosition(id)) as? [Double] == stock[id],
                    "the key stays: the defaults remain the stock every reader asks")
        }
        // A newer row (a write that happened between two starts) survives.
        try await store.upsert(Stand(itemId: "rss:two", entry: [999, t + 10])!)
        let second = StandMirror(store: store)
        second.start(defaults: defaults)
        await second.awaitPendingWrites()
        #expect(try await store.count() == 3)
        #expect(try await store.stand(for: "rss:two")?.position == 999)
    }

    /// A single write of the mirror that threw was
    /// logged and dropped; only the replacement was tried again.
    @Test("a write of the mirror that throws goes again with the next one")
    func aThrownWriteGoesAgain() async throws {
        let defaults = suite()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("stand-mirror-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = try await StandStore(connection: try SQLiteConnection(path: file.path))
        let other = try SQLiteConnection(path: file.path)
        let mirror = StandMirror(store: store)
        defer { ListeningStore.listen(to: defaults, nil) }
        mirror.start(defaults: defaults)
        await mirror.awaitPendingWrites()
        let t = 1_700_000_000_000.0
        try await other.execute("DROP TABLE stand")
        ListeningStore.store("rss:first", entry: [12, t], in: defaults)
        await mirror.awaitPendingWrites()
        // The table is there again; the next write of another title follows.
        _ = try await StandStore(connection: other)
        ListeningStore.store("rss:second", entry: [5, t + 1], in: defaults)
        await mirror.awaitPendingWrites()
        #expect(try await store.stand(for: "rss:second") != nil, "the precondition: the second write landed")
        #expect(try await store.stand(for: "rss:first")?.position == 12, "the write that threw was dropped")
    }

    /// A table that reads and opens as the witness says.
    private nonisolated final class Door: Sendable {
        private let shut = Mutex(true)
        func open() { shut.withLock { $0 = false } }
        func pass() throws { if shut.withLock({ $0 }) { throw CocoaError(.fileReadUnknown) } }
    }

    private func movedPlace() async throws -> (UserDefaults, String, StandStore) {
        let defaults = suite()
        defaults.set(true, forKey: ListeningStore.movedKey)
        defaults.set(true, forKey: ListeningStore.moveStartedKey)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("stand-place-\(UUID().uuidString).sqlite").path
        return (defaults, path, try await StandStore(connection: try SQLiteConnection(path: path)))
    }

    private nonisolated static func stock(at path: String) throws -> ListeningStore.Stock? {
        try MaerDatabase(path: path).readerNow().map { try StandStore.loadNow(reader: $0) }
    }

    @Test("once the table read at last, a removal reaches it: the row does not come back at the next start")
    func aLaterReadLetsRemovalsThrough() async throws {
        let (defaults, path, store) = try await movedPlace()
        defer {
            ListeningStore.listen(to: defaults, nil)
            try? FileManager.default.removeItem(atPath: path)
        }
        let t = 1_700_000_000_000.0
        for id in ["rss:kept", "rss:early", "rss:late"] { try await store.upsert(try #require(Stand(itemId: id, entry: [12, t]))) }
        let door = Door()
        let mirror = StandMirror(store: store, loadNow: {
            try door.pass()
            return try Self.stock(at: path)
        })
        mirror.start(defaults: defaults)
        #expect(ListeningStore.readFailed(in: defaults), "the precondition: the start read nothing")
        ListeningStore.clearBackup("rss:early", epoch: nil, in: defaults)
        await mirror.awaitPendingWrites()
        #expect(try await store.stand(for: "rss:early") != nil, "over an unread table nothing goes")

        door.open()
        #expect(ListeningStore.readAgainAfterFailure(in: defaults))
        ListeningStore.clearBackup("rss:late", epoch: nil, in: defaults)
        await mirror.awaitPendingWrites()
        #expect(try await store.stand(for: "rss:early") == nil, "a removal kept over the failure never reached the table")
        #expect(try await store.stand(for: "rss:late") == nil, "every removal of the run is refused")
        #expect(try await store.stand(for: "rss:kept") != nil)
    }

    @Test("a write over a table that does not open goes with the next one, the later one of a title wins")
    func aWriteOverAShutTableGoesAgain() async throws {
        let defaults = suite()
        let store = try await StandStore(connection: try SQLiteConnection(path: ":memory:"))
        let door = Door()
        let mirror = StandMirror(open: {
            try door.pass()
            return store
        })
        defer { ListeningStore.listen(to: defaults, nil) }
        mirror.start(defaults: defaults)
        let t = 1_700_000_000_000.0
        ListeningStore.store("rss:first", entry: [12, t], epoch: nil, in: defaults)
        ListeningStore.store("rss:first", entry: [30, t + 1], epoch: nil, in: defaults)
        ListeningStore.store("rss:gone", entry: [9, t], epoch: nil, in: defaults)
        ListeningStore.clearBackup("rss:gone", epoch: nil, in: defaults)
        await mirror.awaitPendingWrites()
        door.open()
        ListeningStore.store("rss:second", entry: [5, t + 2], epoch: nil, in: defaults)
        await mirror.awaitPendingWrites()
        #expect(try await store.stand(for: "rss:second") != nil, "the precondition: the table opens")
        #expect(try await store.stand(for: "rss:first")?.position == 30, "a write over a table that did not open is lost")
        #expect(try await store.stand(for: "rss:gone") == nil)
    }

    @Test("an old key taken in late goes only when its row landed; a row that does not land leaves the key")
    func aLateKeyWaitsForItsRow() async throws {
        let (defaults, path, store) = try await movedPlace()
        defer {
            ListeningStore.listen(to: defaults, nil)
            try? FileManager.default.removeItem(atPath: path)
        }
        let t = 1_700_000_000_000.0
        try await store.upsert(try #require(Stand(itemId: "rss:lands", entry: [12, t])))
        try await store.upsert(try #require(Stand(itemId: "rss:stuck", entry: [12, t])))
        defaults.set([250.0, t + 1], forKey: AppStorageKeys.localPosition("rss:lands"))
        defaults.set([250.0, t + 1], forKey: AppStorageKeys.localPosition("rss:stuck"))
        let other = try SQLiteConnection(path: path)
        try await other.execute("""
            CREATE TRIGGER stuck BEFORE INSERT ON stand WHEN NEW.item_id = 'rss:stuck' BEGIN SELECT RAISE(ABORT, 'full'); END
            """)
        let mirror = StandMirror(store: store, loadNow: { try Self.stock(at: path) })
        mirror.start(defaults: defaults)
        await mirror.awaitPendingWrites()
        await mirror.awaitPendingWrites()
        #expect(try await store.stand(for: "rss:lands")?.position == 250, "the precondition: a late key is taken in")
        #expect(defaults.object(forKey: AppStorageKeys.localPosition("rss:lands")) == nil, "a covered key stays")
        #expect(try await store.stand(for: "rss:stuck")?.position == 12, "the precondition: the row did not land")
        #expect(defaults.object(forKey: AppStorageKeys.localPosition("rss:stuck")) as? [Double] == [250, t + 1],
                "the key went though no row holds its listening")
    }
}
#endif
