// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A stand row carries no account: the table's mark names the owner of all
/// of it. A row the start could not read was deleted at a change of account
/// without resting with the account before, and kept it would have belonged
/// to the new one. It now travels raw with the account it came from, as
/// the podcast rows do, and comes back with it, never over a row the new
/// account holds.
@Suite(.serialized)
struct RawStandRestTests {
    private func suite() -> (UserDefaults, String) {
        let name = "raw-stand-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func fileTable() async throws -> (StandStore, SQLiteConnection, @Sendable () throws -> ListeningStore.Stock, URL) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("raw-stand-\(UUID().uuidString).sqlite")
        let store = try await StandStore(connection: try SQLiteConnection(path: file.path))
        let path = file.path
        return (store, try SQLiteConnection(path: path), { try StandStore.loadNow(reader: try SQLiteReader(path: path)) }, file)
    }

    private func plant(_ connection: SQLiteConnection) async throws {
        try await connection.run("INSERT INTO stand (item_id, position, updated_at_ms) VALUES (?, ?, ?)",
                                 [.text("rss:a"), .real(12), .real(1)])
        try await connection.run("INSERT INTO stand (item_id, position, updated_at_ms) VALUES (?, ?, ?)",
                                 [.text("rss:b"), .real(30), .real(2)])
        try await connection.run("INSERT INTO stand (item_id, position, updated_at_ms) VALUES (?, ?, ?)",
                                 [.text("rss:bad"), .text("nicht"), .real(3)])
    }

    @Test("the start reads an unreadable row raw, by its id")
    func theStartKeepsTheRawRow() async throws {
        let (_, connection, loadNow, file) = try await fileTable()
        defer { try? FileManager.default.removeItem(at: file) }
        try await plant(connection)
        let stock = try loadNow()
        #expect(stock.backups.keys.sorted() == ["rss:a", "rss:b"])
        #expect(stock.rawRows.map(\.itemId) == ["rss:bad"])
        #expect(stock.rawRows.first?.position == "nicht")
    }

    @Test("at a change of account the raw row rests with the account before and leaves the table, and comes back with it")
    func theRawRowTravelsAndComesBack() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let (store, connection, loadNow, file) = try await fileTable()
        defer { try? FileManager.default.removeItem(at: file) }
        try await plant(connection)
        defaults.set(true, forKey: ListeningStore.movedKey)
        ListeningStore.installTable(for: defaults, load: { try loadNow() as ListeningStore.Stock? })
        let rss: @Sendable (String) -> Bool = { $0.hasPrefix("rss:") }
        let restOfA = ListeningStore.resting(where: rss, in: defaults)
        #expect(restOfA.rawRows.map(\.itemId) == ["rss:bad"], "the raw row does not rest with its account")
        ListeningStore.replaceForNewOwner(with: nil, where: rss, in: defaults)
        let inB = ListeningStore.resting(where: rss, in: defaults)
        #expect(inB.rawRows.isEmpty, "the raw row stayed with the new account")
        try await store.replaceTravelling(backups: inB.backups, flushed: inB.flushed, raw: inB.rawRows,
                                          travels: rss, also: [])
        #expect(try loadNow().rawRows.isEmpty, "the raw row stayed in the table of the new account")
        // Back to A: its rest comes back whole, the raw row as it lay.
        ListeningStore.replaceForNewOwner(with: restOfA, where: rss, in: defaults)
        let backInA = ListeningStore.resting(where: rss, in: defaults)
        #expect(backInA.rawRows.map(\.itemId) == ["rss:bad"])
        try await store.replaceTravelling(backups: backInA.backups, flushed: backInA.flushed, raw: backInA.rawRows,
                                          travels: rss, also: [])
        let read = try loadNow()
        #expect(read.rawRows.first?.position == "nicht", "the raw row did not come back as it was")
        #expect(read.backups.keys.sorted() == ["rss:a", "rss:b"])
    }

    @Test("a raw row never comes back over a row the account holds")
    func neverOverAHeldRow() async throws {
        let (store, connection, loadNow, file) = try await fileTable()
        defer { try? FileManager.default.removeItem(at: file) }
        try await plant(connection)
        let raw = ListeningStore.RawStand(itemId: "rss:a", position: "alt", updatedAtMs: "0", duration: nil, form: nil)
        try await store.replaceTravelling(backups: ["rss:a": [12, 1]], flushed: [:], raw: [raw],
                                          travels: { $0.hasPrefix("rss:") }, also: [])
        #expect(try loadNow().backups["rss:a"]?.first == 12, "a raw row came over the held one")
    }

    @Test("without an unreadable row the change of account is as before")
    func withoutARawRowAsBefore() async throws {
        let (store, connection, loadNow, file) = try await fileTable()
        defer { try? FileManager.default.removeItem(at: file) }
        try await connection.run("INSERT INTO stand (item_id, position, updated_at_ms) VALUES (?, ?, ?)",
                                 [.text("rss:a"), .real(12), .real(1)])
        try await store.replaceTravelling(backups: ["rss:c": [5, 9]], flushed: [:], raw: [],
                                          travels: { $0.hasPrefix("rss:") }, also: [])
        let read = try loadNow()
        #expect(read.backups == ["rss:c": [5, 9]])
        #expect(read.rawRows.isEmpty)
    }

    /// The rows of `stand_flushed` were still read only
    /// when whole; one that did not read counted as skipped, and the change
    /// of account deleted it with the rows of the account that left.
    @Test("an unreadable row of the flushed stands rests with its account and comes back with it")
    func theRawFlushedRowTravelsAndComesBack() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let (store, connection, loadNow, file) = try await fileTable()
        defer { try? FileManager.default.removeItem(at: file) }
        try await plant(connection)
        try await connection.run("INSERT INTO stand_flushed (item_id, position, flushed_at_ms) VALUES (?, ?, ?)",
                                 [.text("rss:a"), .real(10), .real(1)])
        try await connection.run("INSERT INTO stand_flushed (item_id, position, flushed_at_ms) VALUES (?, ?, ?)",
                                 [.text("rss:gone"), .text("x"), .real(2)])
        #expect(try loadNow().rawFlushed.map(\.itemId) == ["rss:gone"], "the start does not keep the row raw")
        defaults.set(true, forKey: ListeningStore.movedKey)
        ListeningStore.installTable(for: defaults, load: { try loadNow() as ListeningStore.Stock? })
        let rss: @Sendable (String) -> Bool = { $0.hasPrefix("rss:") }
        let restOfA = ListeningStore.resting(where: rss, in: defaults)
        #expect(restOfA.rawFlushed.map(\.itemId) == ["rss:gone"], "the raw flushed row does not rest with its account")
        ListeningStore.replaceForNewOwner(with: nil, where: rss, in: defaults)
        let inB = ListeningStore.resting(where: rss, in: defaults)
        try await store.replaceTravelling(backups: inB.backups, flushed: inB.flushed, raw: inB.rawRows,
                                          rawFlushed: inB.rawFlushed, travels: rss, also: [])
        ListeningStore.replaceForNewOwner(with: restOfA, where: rss, in: defaults)
        let backInA = ListeningStore.resting(where: rss, in: defaults)
        try await store.replaceTravelling(backups: backInA.backups, flushed: backInA.flushed, raw: backInA.rawRows,
                                          rawFlushed: backInA.rawFlushed, travels: rss, also: [])
        let flushedRows = try await connection.query("SELECT item_id, position FROM stand_flushed WHERE item_id = 'rss:gone'")
        #expect(flushedRows.first?["position"]?.string == "x", "the raw flushed row did not come back as it lay")
    }

    @Test("a rest in the old form reads as before, and a raw part this build cannot read is skipped, not the rest")
    func oldAndForeignRestsRead() throws {
        let old = Data(#"{"backups":{"rss:a":[12,1]},"flushed":{}}"#.utf8)
        let readOld = try JSONDecoder().decode(ListeningStore.Resting.self, from: old)
        #expect(readOld.backups == ["rss:a": [12, 1]] && readOld.rawRows.isEmpty)
        let foreign = Data(#"{"backups":{"rss:a":[12,1]},"flushed":{},"rawRows":{"a newer":"form"}}"#.utf8)
        let since = Date()
        let readForeign = try JSONDecoder().decode(ListeningStore.Resting.self, from: foreign)
        #expect(readForeign.backups == ["rss:a": [12, 1]], "a raw part of another form threw the whole rest away")
        #expect(readForeign.rawRows.isEmpty)
        #expect(try !AppLogLines.library(since: since, prefix: "STAND rest: rawRows not read").isEmpty, "the raw part went without a line")
    }
}
#endif
