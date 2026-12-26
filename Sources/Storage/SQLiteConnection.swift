// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import SQLite3
import Synchronization

/// A value as SQLite carries it. The hull speaks this and nothing else.
nonisolated enum SQLiteValue: Equatable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)

    var int64: Int64? { if case .integer(let v) = self { return v } else { return nil } }
    var double: Double? {
        switch self {
        case .real(let v): return v
        case .integer(let v): return Double(v)
        default: return nil
        }
    }
    var string: String? { if case .text(let v) = self { return v } else { return nil } }
    var data: Data? { if case .blob(let v) = self { return v } else { return nil } }
    /// A key as it lies in any column type but NULL: SQLite holds what was
    /// bound, whatever the column says. For rows carried as they lie.
    var keyText: String? {
        switch self {
        case .text(let v): return v
        case .integer(let v): return String(v)
        case .real(let v): return String(v)
        case .blob(let v): return String(data: v, encoding: .utf8)
        case .null: return nil
        }
    }
    /// A payload as it lies: a blob, or the bytes of a text. For rows
    /// carried as they lie; a text payload reads among the undecoded rows
    /// and no longer drops out of them.
    var payloadBytes: Data? {
        switch self {
        case .blob(let v): return v
        case .text(let v): return Data(v.utf8)
        default: return nil
        }
    }
}

nonisolated enum SQLiteError: Error, Equatable {
    case open(String)
    case prepare(String, sql: String)
    case bind(index: Int, sql: String)
    case step(String, sql: String)
}

/// The thin hull over the system's SQLite (Rule 4: no dependency). One
/// actor per database file: every statement runs serialized, prepared per
/// call, bound by position, read row by row. Errors are thrown, never
/// swallowed. WAL journal, foreign keys on. The schema version lives per
/// table family in `MaerDatabase` (`schemaVersion(of:)`), not in the file's
/// one `user_version`.
actor SQLiteConnection {
    // unsafe because the handle is touched outside the actor only in
    // `deinit`, when no other reference to the connection exists any more.
    nonisolated(unsafe) private var db: OpaquePointer?
    let path: String
    /// Its own among all connections this process opened. An address is not:
    /// a later connection can lie where a closed one lay.
    nonisolated let number: Int
    private static let opened = Mutex(0)

    /// Opens (creating) the database at `path`. `":memory:"` for tests.
    init(path: String) throws {
        self.path = path
        number = Self.opened.withLock { $0 += 1; return $0 }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let opened = handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            if let handle { sqlite3_close(handle) }
            throw SQLiteError.open(message)
        }
        db = opened
        try SQLiteStatements.exec(opened, "PRAGMA journal_mode=WAL")
        try SQLiteStatements.exec(opened, "PRAGMA foreign_keys=ON")
        try SQLiteStatements.exec(opened, "PRAGMA journal_size_limit=\(Self.journalSizeLimit)")
    }

    /// The most bytes the journal keeps on disk after it was written back.
    /// Without a limit the file stays as large as its largest burst (a
    /// first start pours every row in) until the checkpoint on the way to
    /// the background truncates it.
    static let journalSizeLimit = 4 * 1024 * 1024

    deinit {
        if let db { sqlite3_close(db) }
    }

    /// How many rows this connection changed since it opened, in every
    /// table: what a reader read stays true while the count stands.
    func totalChanges() -> Int64 {
        db.map { sqlite3_total_changes64($0) } ?? -1
    }

    // MARK: - Statements

    /// A statement without parameters (DDL, pragmas, small writes).
    func execute(_ sql: String) throws {
        guard let db else { throw SQLiteError.open("closed") }
        try SQLiteStatements.exec(db, sql)
    }

    /// A write with positional parameters (`?`). Returns the changed rows.
    @discardableResult
    func run(_ sql: String, _ params: [SQLiteValue] = []) throws -> Int {
        guard let db else { throw SQLiteError.open("closed") }
        let statement = try SQLiteStatements.prepare(db, sql, params)
        defer { sqlite3_finalize(statement) }
        let rc = sqlite3_step(statement)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
            throw SQLiteError.step(String(cString: sqlite3_errmsg(db)), sql: sql)
        }
        return Int(sqlite3_changes(db))
    }

    /// A read with positional parameters. Rows as column name to value.
    func query(_ sql: String, _ params: [SQLiteValue] = []) throws -> [[String: SQLiteValue]] {
        guard let db else { throw SQLiteError.open("closed") }
        return try SQLiteStatements.query(db, sql, params)
    }

    /// What a checkpoint did: WAL frames before, frames written back.
    struct Checkpoint: Sendable, Equatable {
        let framesInLog: Int
        let framesCheckpointed: Int
        let busy: Bool
    }

    /// Writes the journal back into the file and truncates it. iOS ends
    /// the app without a clean close, and a copy of the `.sqlite` alone
    /// (backups, tools) would lose whatever still sits in the journal.
    func checkpoint() throws -> Checkpoint {
        let row = try query("PRAGMA wal_checkpoint(TRUNCATE)").first ?? [:]
        return Checkpoint(framesInLog: Int(row["log"]?.int64 ?? 0),
                          framesCheckpointed: Int(row["checkpointed"]?.int64 ?? 0),
                          busy: (row["busy"]?.int64 ?? 0) != 0)
    }

    /// The pages of the file and the free ones among them. Without
    /// `auto_vacuum` a deletion leaves its pages in the file as free pages;
    /// this is the number that says whether that matters.
    struct Pages: Sendable, Equatable {
        let total: Int
        let free: Int
    }

    func pages() throws -> Pages {
        Pages(total: Int(try query("PRAGMA page_count").first?["page_count"]?.int64 ?? 0),
              free: Int(try query("PRAGMA freelist_count").first?["freelist_count"]?.int64 ?? 0))
    }

    /// A statement with its bound parameters, for a batch.
    struct Statement: Sendable {
        let sql: String
        let params: [SQLiteValue]
        init(_ sql: String, _ params: [SQLiteValue] = []) {
            self.sql = sql
            self.params = params
        }
    }

    /// Runs the statements as ONE transaction, on the actor, with no
    /// suspension between them: several stores share this connection, and
    /// a transaction that awaited between its statements let another
    /// store's BEGIN land inside it (measured in the simulator: "cannot
    /// start a transaction within a transaction"). A thrown error rolls
    /// back and is rethrown. Returns the sum of changed rows.
    @discardableResult
    func transaction(_ statements: [Statement]) throws -> Int {
        try execute("BEGIN IMMEDIATE")
        do {
            var changed = 0
            for statement in statements {
                changed += try run(statement.sql, statement.params)
            }
            try execute("COMMIT")
            return changed
        } catch {
            do {
                try execute("ROLLBACK")
            } catch let rollback {
                Logger.library.error("SQLITE rollback failed: \(FailureReason.of(rollback), privacy: .public)")
            }
            throw error
        }
    }
}
