// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// One listening state as the row backend holds it: the same numbers the
/// defaults entry carries (`[position, updatedAtMs, duration?, form?]`, see
/// `ProgressMark.entry`), so the merge rules over `[Double]` stay untouched
/// and every entry reads back in exactly the shape it went in.
nonisolated struct Stand: Equatable, Sendable {
    var itemId: String
    var position: Double
    var updatedAtMs: Double
    var duration: Double?
    /// Slot 3, `ProgressMark.StartedForm.rawValue`. Kept as the raw number:
    /// the row backend carries the entry, it does not interpret it.
    var form: Double?
    /// Slot 4, who heard an episode of Audiobookshelf (`StandPerson`).
    var person: Double?

    /// The defaults shape, for every reader that still speaks it. A form
    /// needs slot 2 occupied, so it carries a 0 there when no duration is
    /// known, the same way `ProgressMark.entry` builds it.
    var entry: [Double] {
        if let person { return [position, updatedAtMs, duration ?? 0, form ?? 0, person] }
        if let form { return [position, updatedAtMs, duration ?? 0, form] }
        if let duration { return [position, updatedAtMs, duration] }
        return [position, updatedAtMs]
    }

    /// From the defaults shape; nil when the entry carries no moment.
    init?(itemId: String, entry: [Double]) {
        guard entry.count >= 2 else { return nil }
        self.itemId = itemId
        self.position = entry[0]
        self.updatedAtMs = entry[1]
        self.duration = entry.count > 2 ? entry[2] : nil
        self.form = entry.count > 3 ? entry[3] : nil
        self.person = StandPerson.number(in: entry)
    }

    init(itemId: String, position: Double, updatedAtMs: Double, duration: Double?, form: Double? = nil, person: Double? = nil) {
        self.itemId = itemId
        self.position = position
        self.updatedAtMs = updatedAtMs
        self.duration = duration
        self.form = form
        self.person = person
    }
}

/// The `stand` table: one row per title, the record that Mär-Sync and
/// CloudKit carry as well. Writes are upserts, the import from the defaults
/// runs in one transaction and never shrinks a filled table to nothing.
actor StandStore {
    static let family = "stand"
    static let schemaVersion = 2

    private let connection: SQLiteConnection

    init(connection: SQLiteConnection) async throws {
        self.connection = connection
        try await connection.execute("""
            CREATE TABLE IF NOT EXISTS stand (
                item_id TEXT PRIMARY KEY,
                position REAL NOT NULL,
                updated_at_ms REAL NOT NULL,
                duration REAL,
                started_form REAL,
                person REAL,
                person_at_ms REAL
            )
            """)
        // Version 1 has no person. Each column is asked for by itself, so a
        // change that broke off goes on where it stopped; no row moves.
        let columns = try await connection.query("PRAGMA table_info(stand)").compactMap { $0["name"]?.string }
        for name in ["person", "person_at_ms"] where !columns.contains(name) {
            try await connection.execute("ALTER TABLE stand ADD COLUMN \(name) REAL")
        }
        try await connection.execute("CREATE INDEX IF NOT EXISTS stand_updated ON stand(updated_at_ms)")
        // What this device last pushed, per title: the second family of the
        // stock, in a table of its own so the row the carriers know stays
        // as it is.
        try await connection.execute("""
            CREATE TABLE IF NOT EXISTS stand_flushed (
                item_id TEXT PRIMARY KEY,
                position REAL NOT NULL,
                flushed_at_ms REAL NOT NULL
            )
            """)
        if try await connection.schemaVersion(of: Self.family) < Self.schemaVersion {
            try await connection.setSchemaVersion(Self.schemaVersion, of: Self.family)
        }
    }

    /// What an insert does over a row with the same id.
    enum OverARow {
        /// Takes its place.
        case replace
        /// Takes its place only when newer than it.
        case replaceIfNewer
        /// Leaves it.
        case keep
    }

    /// The one insert of a stand row; `values` in the order of the columns
    /// item_id, position, updated_at_ms, duration, started_form, person. The
    /// person stands beside the moment it was written with: version 1 of the
    /// table writes a later stand and leaves both, and then nobody is named.
    nonisolated static func standInsert(_ values: [SQLiteValue], over row: OverARow) -> SQLiteConnection.Statement {
        let update = """
            DO UPDATE SET position = excluded.position, updated_at_ms = excluded.updated_at_ms,
                duration = excluded.duration, started_form = excluded.started_form,
                person = excluded.person, person_at_ms = excluded.person_at_ms
            """
        let conflict = switch row {
        case .replace: update
        case .replaceIfNewer: update + " WHERE excluded.updated_at_ms > stand.updated_at_ms"
        case .keep: "DO NOTHING"
        }
        return .init("""
            INSERT INTO stand (item_id, position, updated_at_ms, duration, started_form, person, person_at_ms)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(item_id) \(conflict)
            """, values + [values[2]])
    }

    /// The values of a readable stand for `standInsert`.
    nonisolated static func standValues(_ stand: Stand) -> [SQLiteValue] {
        [.text(stand.itemId), .real(stand.position), .real(stand.updatedAtMs),
         stand.duration.map { .real($0) } ?? .null, stand.form.map { .real($0) } ?? .null,
         stand.person.map { .real($0) } ?? .null]
    }

    /// The one insert of a flushed row; `values` in the order item_id,
    /// position, flushed_at_ms.
    nonisolated static func flushedInsert(_ values: [SQLiteValue], over row: OverARow) -> SQLiteConnection.Statement {
        let update = "DO UPDATE SET position = excluded.position, flushed_at_ms = excluded.flushed_at_ms"
        let conflict = switch row {
        case .replace: update
        case .replaceIfNewer: update + " WHERE excluded.flushed_at_ms > stand_flushed.flushed_at_ms"
        case .keep: "DO NOTHING"
        }
        return .init("""
            INSERT INTO stand_flushed (item_id, position, flushed_at_ms) VALUES (?, ?, ?)
            ON CONFLICT(item_id) \(conflict)
            """, values)
    }

    func upsert(_ stand: Stand) async throws {
        let statement = Self.standInsert(Self.standValues(stand), over: .replace)
        try await connection.run(statement.sql, statement.params)
    }

    /// Like `upsert`, but over a row only when the stand is newer than it:
    /// the write of a run whose stock was not read from this table, which
    /// may add what is newer and never set an older stand over a row.
    func upsertIfNewer(_ stand: Stand) async throws {
        let statement = Self.standInsert(Self.standValues(stand), over: .replaceIfNewer)
        try await connection.run(statement.sql, statement.params)
    }

    /// The travelling part of the rows made exactly `backups` and `flushed`
    /// (what `travels` names and they lack goes), with `also` in the same
    /// transaction: the replacement of the stock at a change of account and
    /// its mark (`OwnerMark`), landing together or not at all.
    func replaceTravelling(backups: [String: [Double]], flushed: [String: [Double]],
                           raw: [ListeningStore.RawStand] = [],
                           rawFlushed: [ListeningStore.RawStand] = [],
                           travels: @Sendable (String) -> Bool,
                           also: [SQLiteConnection.Statement]) async throws {
        let standIds = try await connection.query("SELECT item_id FROM stand").compactMap { $0["item_id"]?.string }
        let flushedIds = try await connection.query("SELECT item_id FROM stand_flushed").compactMap { $0["item_id"]?.string }
        var statements: [SQLiteConnection.Statement] = []
        for id in standIds where travels(id) && backups[id].flatMap({ Stand(itemId: id, entry: $0) }) == nil {
            statements.append(.init("DELETE FROM stand WHERE item_id = ?", [.text(id)]))
        }
        for (id, entry) in backups {
            guard let stand = Stand(itemId: id, entry: entry) else { continue }
            statements.append(Self.standInsert(Self.standValues(stand), over: .replace))
        }
        // Raw rows of the account that comes, as they lay, never over a row
        // it holds readable; a raw row of the account that leaves went with
        // the deletions above, since the stock does not hold it.
        var rawSkipped = 0
        for row in raw where travels(row.itemId) && backups[row.itemId] == nil {
            guard let position = row.position, let updated = row.updatedAtMs else { rawSkipped += 1; continue }
            let duration: SQLiteValue = row.duration.map { SQLiteValue.text($0) } ?? SQLiteValue.null
            let form: SQLiteValue = row.form.map { SQLiteValue.text($0) } ?? SQLiteValue.null
            let values: [SQLiteValue] = [.text(row.itemId), .text(position), .text(updated), duration, form, .null]
            statements.append(Self.standInsert(values, over: .keep))
        }
        if rawSkipped > 0 { Logger.library.error("STAND raw rows without position or moment not written=\(rawSkipped)") }
        if !raw.isEmpty { Logger.library.notice("STAND raw rows carried=\(raw.count)") }
        for id in flushedIds where travels(id) && (flushed[id]?.count ?? 0) < 2 {
            statements.append(.init("DELETE FROM stand_flushed WHERE item_id = ?", [.text(id)]))
        }
        for (id, entry) in flushed where entry.count >= 2 {
            statements.append(Self.flushedInsert([.text(id), .real(entry[0]), .real(entry[1])], over: .replace))
        }
        // The raw flushed rows of the account that comes, as they lay, never
        // over a row it holds readable. Before, an unreadable flushed row was
        // deleted with the account that left and rested nowhere.
        for row in rawFlushed where travels(row.itemId) && (flushed[row.itemId]?.count ?? 0) < 2 {
            guard let position = row.position, let at = row.updatedAtMs else { continue }
            statements.append(Self.flushedInsert([.text(row.itemId), .text(position), .text(at)], over: .keep))
        }
        if !rawFlushed.isEmpty { Logger.library.notice("STAND raw flushed rows carried=\(rawFlushed.count)") }
        _ = try await connection.transaction(statements + also)
    }

    /// One title's stand; a row that is there but does not read is said like
    /// in `all()`, and answers nil like a missing one.
    func stand(for itemId: String) async throws -> Stand? {
        guard let row = try await connection.query("SELECT * FROM stand WHERE item_id = ?",
                                                   [.text(itemId)]).first else { return nil }
        let stand = Self.stand(from: row)
        Self.sayRowsSkipped(stand == nil ? 1 : 0, by: "one")
        return stand
    }

    func all() async throws -> [String: Stand] {
        var out: [String: Stand] = [:]
        var skipped = 0
        for row in try await connection.query("SELECT * FROM stand") {
            if let stand = Self.stand(from: row) { out[stand.itemId] = stand } else { skipped += 1 }
        }
        Self.sayRowsSkipped(skipped, by: "all")
        return out
    }

    /// A row that does not read, as text, when it carries its id; a row
    /// without an id cannot be addressed and stays counted only.
    nonisolated static func rawStand(from row: [String: SQLiteValue]) -> ListeningStore.RawStand? {
        guard let id = row["item_id"]?.string, !id.isEmpty else { return nil }
        return ListeningStore.RawStand(itemId: id, position: rawText(row["position"]),
                                       updatedAtMs: rawText(row["updated_at_ms"]),
                                       duration: rawText(row["duration"]), form: rawText(row["started_form"]))
    }

    /// An unreadable row of `stand_flushed` as it lies, by its id; its moment
    /// rides in `updatedAtMs`.
    nonisolated static func rawFlushed(from row: [String: SQLiteValue]) -> ListeningStore.RawStand? {
        guard let id = row["item_id"]?.string, !id.isEmpty else { return nil }
        return ListeningStore.RawStand(itemId: id, position: rawText(row["position"]),
                                       updatedAtMs: rawText(row["flushed_at_ms"]), duration: nil, form: nil)
    }

    private nonisolated static func rawText(_ value: SQLiteValue?) -> String? {
        switch value {
        case .text(let value): return value
        case .real(let value): return String(value)
        case .integer(let value): return String(value)
        default: return nil
        }
    }

    /// A row that does not read (SQLite keeps text in a `REAL` column, and a
    /// `TEXT` key may be NULL) is counted and said, never dropped silently;
    /// what is loaded stays the same.
    private nonisolated static func sayRowsSkipped(_ skipped: Int, by caller: String) {
        guard skipped > 0 else { return }
        Logger.library.error("STAND rows skipped=\(skipped) by=\(caller, privacy: .public)")
    }

    func count() async throws -> Int {
        Int(try await connection.query("SELECT count(*) AS n FROM stand").first?["n"]?.int64 ?? 0)
    }

    func remove(itemId: String) async throws {
        try await connection.run("DELETE FROM stand WHERE item_id = ?", [.text(itemId)])
    }

    /// The one-time import from the defaults entries, in one transaction.
    /// Idempotent (a second run upserts the same rows) and never a shrink:
    /// an empty import over a filled table changes nothing, and a row that
    /// already carries a newer moment is left alone.
    @discardableResult
    func importEntries(_ entries: [String: [Double]]) async throws -> Int {
        let stands = entries.compactMap { Stand(itemId: $0.key, entry: $0.value) }
        guard !stands.isEmpty else {
            let kept = try await count()
            Logger.library.notice("STAND import: nothing to import, table kept (\(kept) rows)")
            return 0
        }
        // One transaction on the connection actor, without a suspension
        // inside it (the other stores share the connection).
        let statements = stands.map { Self.standInsert(Self.standValues($0), over: .replaceIfNewer) }
        let imported = try await connection.transaction(statements)
        Logger.library.notice("STAND import: offered=\(stands.count) written=\(imported)")
        return imported
    }

    /// Both tables read synchronously, in the shape the store holds: for the
    /// start, whose readers ask without an await. EMPTY when the tables do
    /// not exist yet; THROWS when the read fails, so "nothing there" and
    /// "could not read" never look the same.
    nonisolated static func loadNow(reader: SQLiteReader) throws -> ListeningStore.Stock {
        var stock = ListeningStore.Stock()
        let tables = Set(try reader.query("SELECT name FROM sqlite_master WHERE type = 'table'")
            .compactMap { $0["name"]?.string })
        if tables.contains("stand") {
            // Every column: before the first opening the table can be of
            // version 1, which has no person.
            for row in try reader.query("SELECT * FROM stand") {
                if let stand = stand(from: row) {
                    stock.backups[stand.itemId] = stand.entry
                } else {
                    stock.skippedRows += 1
                    // Kept as it lies, by its id: it rests with the account it
                    // came from at a change of account (`RawStand`).
                    if let raw = rawStand(from: row) { stock.rawRows.append(raw) }
                }
            }
            stock.rawRows.sort { $0.itemId < $1.itemId }
        }
        if tables.contains("stand_flushed") {
            for row in try reader.query("SELECT item_id, position, flushed_at_ms FROM stand_flushed") {
                if let id = row["item_id"]?.string, let position = row["position"]?.double,
                   let at = row["flushed_at_ms"]?.double {
                    stock.flushed[id] = [position, at]
                } else {
                    stock.skippedRows += 1
                    // Kept as it lies, by its id, like an unreadable stand
                    // row: it rests with its account (`Resting.rawFlushed`).
                    if let raw = rawFlushed(from: row) { stock.rawFlushed.append(raw) }
                }
            }
            stock.rawFlushed.sort { $0.itemId < $1.itemId }
        }
        sayRowsSkipped(stock.skippedRows, by: "start")
        return stock
    }

    /// Removes the rows of the named titles in one transaction: removals
    /// the chain had not written yet when the app ended. The caller names
    /// them; a row that arrives meanwhile is never taken for not being
    /// named somewhere else. Returns how many went.
    @discardableResult
    func remove(itemIds: Set<String>) async throws -> Int {
        guard !itemIds.isEmpty else { return 0 }
        let statements = itemIds.sorted().map { SQLiteConnection.Statement("DELETE FROM stand WHERE item_id = ?", [.text($0)]) }
        return try await connection.transaction(statements)
    }

    // MARK: - What this device last pushed

    func upsertFlushed(itemId: String, entry: [Double]) async throws {
        guard entry.count >= 2 else { return }
        let statement = Self.flushedInsert([.text(itemId), .real(entry[0]), .real(entry[1])], over: .replace)
        try await connection.run(statement.sql, statement.params)
    }

    /// Like `upsertFlushed`, but over a row only when the entry is newer.
    func upsertFlushedIfNewer(itemId: String, entry: [Double]) async throws {
        guard entry.count >= 2 else { return }
        let statement = Self.flushedInsert([.text(itemId), .real(entry[0]), .real(entry[1])], over: .replaceIfNewer)
        try await connection.run(statement.sql, statement.params)
    }

    func removeFlushed(itemId: String) async throws {
        try await connection.run("DELETE FROM stand_flushed WHERE item_id = ?", [.text(itemId)])
    }

    func allFlushed() async throws -> [String: [Double]] {
        try await allFlushedCounted().rows
    }

    /// The flushed rows and how many did not read; a row that does not
    /// read is said like in `all()`. Before, it was left out in silence.
    func allFlushedCounted() async throws -> (rows: [String: [Double]], skipped: Int) {
        var out: [String: [Double]] = [:]
        var skipped = 0
        for row in try await connection.query("SELECT item_id, position, flushed_at_ms FROM stand_flushed") {
            if let id = row["item_id"]?.string, let position = row["position"]?.double,
               let at = row["flushed_at_ms"]?.double {
                out[id] = [position, at]
            } else {
                skipped += 1
            }
        }
        Self.sayRowsSkipped(skipped, by: "allFlushed")
        return (out, skipped)
    }

    /// Brings the flushed table to the stock's entries, in one transaction.
    /// With `among`, only those rows can go: the ones that were there when
    /// the caller read the stock; a row that arrived since stays. An entry
    /// goes over a row only when it is newer, as the rows' import does: a
    /// mark written since the read is never set back. Returns written and
    /// removed rows.
    @discardableResult
    func replaceFlushed(with entries: [String: [Double]],
                        among: Set<String>? = nil) async throws -> (written: Int, removed: Int) {
        let held = try await allFlushed()
        let gone = held.keys.filter { entries[$0] == nil && (among?.contains($0) ?? true) }
        var statements = gone.map { SQLiteConnection.Statement("DELETE FROM stand_flushed WHERE item_id = ?", [.text($0)]) }
        let changed = entries.filter { $0.value.count >= 2 && held[$0.key] != Array($0.value.prefix(2)) }
        statements += changed.map { entry in
            Self.flushedInsert([.text(entry.key), .real(entry.value[0]), .real(entry.value[1])], over: .replaceIfNewer)
        }
        guard !statements.isEmpty else { return (0, 0) }
        let rows = try await connection.transaction(statements)
        return (rows - gone.count, gone.count)
    }

    /// Nil for a row that does not read; every caller counts it and says it
    /// through `sayRowsSkipped`.
    private nonisolated static func stand(from row: [String: SQLiteValue]) -> Stand? {
        guard let id = row["item_id"]?.string, let position = row["position"]?.double,
              let updated = row["updated_at_ms"]?.double else { return nil }
        return Stand(itemId: id, position: position, updatedAtMs: updated,
                     duration: row["duration"]?.double, form: row["started_form"]?.double,
                     person: row["person_at_ms"]?.double == updated ? row["person"]?.double : nil)
    }
}
