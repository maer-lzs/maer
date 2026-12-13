// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The keepers' one door for the app's two ends: every keeper registers
/// itself, `RowKeepers.awaitAll` waits for every living chain, and what
/// died is forgotten.
@MainActor
struct RowKeeperTests {
    private func database() throws -> (MaerDatabase, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("keeper-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path), directory)
    }

    @Test("awaitAll waits for every living chain, a keeper registers when created, a dead one drops out")
    func awaitAllSettlesEveryLivingKeeper() async throws {
        let (database, directory) = try database()
        defer { try? FileManager.default.removeItem(at: directory) }
        let before = RowKeepers.count
        var keeper: RowKeeper<[String]>? = RowKeeper(database: database, table: .playQueue, label: "PROBE")
        #expect(RowKeepers.count == before + 1, "a keeper registers itself on creation")
        keeper?.write(emptying: .refused) { ["k": ["a"]] }
        keeper?.write(emptying: .refused) { ["k": ["a", "b"]] }
        let waited = await RowKeepers.awaitAll()
        #expect(waited >= 1)
        let reader = try #require(try database.readerNow())
        #expect(try KeyedRowStore<[String]>.loadNow(table: .playQueue, reader: reader).rows["k"] == ["a", "b"],
                "after awaitAll the last write has landed")
        // Counted again right before the drop: across the wait above, other
        // suites running in parallel create keepers of their own.
        let alive = RowKeepers.count
        keeper = nil
        #expect(RowKeepers.count == alive - 1, "a dead keeper is forgotten")
    }

    /// Rows that do not open at one moment (before the first unlock) open at
    /// the next write: a failed opening is not held for the run.
    @Test("if the rows do not open once, the next write opens anew and lands")
    func aFailedOpeningIsAskedAgain() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("keeper-late-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path)
        let keeper = RowKeeper<[String]>(database: database, table: .playQueue, label: "PROBE-LATE")
        keeper.write(emptying: .refused) { ["k": ["a"]] }
        await keeper.awaitPendingWrites()
        #expect(throws: (any Error).self, "the precondition: the rows do not open while the folder is missing") {
            _ = try database.connection()
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        keeper.write(emptying: .refused) { ["k": ["a", "b"]] }
        await keeper.awaitPendingWrites()
        let reader = try #require(try database.readerNow())
        #expect(try KeyedRowStore<[String]>.loadNow(table: .playQueue, reader: reader).rows["k"] == ["a", "b"],
                "the write after a failed opening ended without opening again")
    }

    /// The totals' rows that do not open once (before the first unlock) open
    /// at the next save: a failed opening is not held for the run.
    @Test("if the totals' rows do not open once, the next save opens anew and lands")
    func theTotalsOpenAgainAfterAFailedOpening() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("stats-late-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path)
        let stats = ListeningStatsStore(carrier: KeyValueStatsCarrier(store: InMemoryCloudStore()), database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory())
        stats.addSeconds(60)
        stats.flush()
        await stats.awaitPendingWrites()
        #expect(throws: (any Error).self, "the precondition: the rows do not open while the folder is missing") {
            _ = try database.connection()
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        stats.addSeconds(60)
        stats.flush()
        await stats.awaitPendingWrites()
        let reader = try #require(try database.readerNow())
        let days = try KeyedRowStore<Int>.loadNow(table: .statsDay, reader: reader).rows
        #expect(days.values.reduce(0, +) == 120, "the save after a failed opening ended without opening again")
    }

    /// The case above fails at the read before the rows open; an opening
    /// that fails after a good read (the tables do not set up) is held by
    /// the task of the first try. It is given up, so the next save asks anew.
    @Test("a failed opening of the totals' rows is given up, not held for the run", .needsTheSources)
    @MainActor func aFailedOpeningOfTheTotalsIsGivenUp() throws {
        let stats = try FetchAnswerTests.squeezedSource("Sources/Models/ListeningStats.swift")
        #expect(stats.contains("if rows == nil { rowsOpening = nil }"), "a failed opening is answered from its task for the run")
    }

    /// The totals keep a chain of their own; it writes to the rows, so the
    /// app's two ends wait for it like for every row chain.
    @Test("awaitAll also waits for the statistics' own chain")
    func awaitAllSettlesTheTotals() async throws {
        let (database, directory) = try database()
        defer { try? FileManager.default.removeItem(at: directory) }
        let before = RowKeepers.count
        let stats = ListeningStatsStore(carrier: KeyValueStatsCarrier(store: InMemoryCloudStore()), database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory())
        #expect(RowKeepers.count == before + 1, "the totals register their chain on creation")
        stats.addSeconds(120)
        stats.flush()
        await RowKeepers.awaitAll()
        let reader = try #require(try database.readerNow())
        let days = try KeyedRowStore<Int>.loadNow(table: .statsDay, reader: reader).rows
        #expect(days.values.reduce(0, +) == 120, "after awaitAll the totals' last write has landed")
    }

    /// Who opens the database's one connection, and how the app's two ends
    /// wait for what that writes: every row chain registers itself, the
    /// totals register their own chain, the stand rows are waited on by
    /// name, and one reader writes nothing. Both directions: a new opener is
    /// a chain nobody waits for until it is named here.
    static let openers: [String: String] = [
        "RowKeeper.swift": "the keepers write through `RowChain`, which registers itself",
        "LibraryViewModel.swift": "the library rows write through `RowChain` (LIBROWS)",
        "PodcastSubscriptions.swift": "the podcast rows write through `RowChain` (SUBROWS)",
        "ListeningStats.swift": "the totals' own chain registers itself (`RowKeepers.register`)",
        "StandMirror.swift": "the stand rows, waited on by name in `awaitAll`",
        "MaerDatabase.swift": "the Siri book query reads the library rows and writes nothing",
    ]

    @Test("every write chain into the database is registered or awaited by name before the checkpoint runs", .needsTheSources)
    func everyWriterIsWaitedForBeforeTheCheckpoint() throws {
        var found: Set<String> = []
        var codeOf: [String: String] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let code = SyncContractFenceTests.stripped(try SourceTree.text(file))
            codeOf[file.lastPathComponent] = code
            if code.contains(".connection()") { found.insert(file.lastPathComponent) }
        }
        #expect(found.contains("RowKeeper.swift"), "the fence read the sources")
        #expect(found == Set(Self.openers.keys), "an opener of the connection nobody waits for, or a named one gone: \(found.symmetricDifference(Set(Self.openers.keys)).sorted())")
        #expect(codeOf["RowChain.swift"]?.contains("RowKeepers.register(owner: self)") == true, "a row chain no longer registers")
        // The totals write on a row chain, which registers itself.
        #expect(codeOf["ListeningStats.swift"]?.contains("RowChain<ListeningStatsData>(label:") == true, "the totals no longer write on a registered chain")
        let keepers = try #require(codeOf["RowKeeper.swift"])
        let awaitAll = try #require(keepers.range(of: "static func awaitAll()").map { String(keepers[$0.upperBound...].prefix(500)) })
        #expect(awaitAll.contains("StandMirror.shared.awaitPendingWrites()"), "the stand rows are no longer waited on")
        let app = try #require(codeOf["MaerApp.swift"])
        let ends = try #require(app.range(of: "await RowKeepers.awaitAll()"))
        let checkpoint = try #require(app.range(of: "await MaerDatabase.shared.checkpoint()"))
        #expect(ends.upperBound <= checkpoint.lowerBound, "the checkpoint runs before the chains landed")
    }

    @Test("the permission to empty applies at the moment of the call: only if the action itself left it empty")
    func thePermissionIsFixedAtTheCall() {
        #expect(RowEmptying.allowed.atCall(memoryIsEmpty: true) == .allowed)
        #expect(RowEmptying.allowed.atCall(memoryIsEmpty: false) == .refused, "a permission granted while rows stood")
        #expect(RowEmptying.refused.atCall(memoryIsEmpty: true) == .refused)
        #expect(RowEmptying.refused.atCall(memoryIsEmpty: false) == .refused)
    }

    @Test("a refused emptying speaks by its case: later write, narrowed permission, suspicion")
    func aRefusedWipeSpeaksByItsCase() {
        #expect(WipeRefusal.of(laterQueued: true, narrowedPermission: false) == .laterQueued)
        #expect(WipeRefusal.of(laterQueued: true, narrowedPermission: true) == .laterQueued)
        #expect(WipeRefusal.of(laterQueued: false, narrowedPermission: true) == .narrowedPermission,
                "an intent that only does not cover the list is no suspicion")
        #expect(WipeRefusal.of(laterQueued: false, narrowedPermission: false) == .suspected)
    }

    /// The memory of a witness, shared by the calls and by the chain.
    @MainActor private final class ListMemory { var rows: [String: [String]] = [:] }

    /// A write allowed to empty, handed over while a row still stood, and a
    /// refused change that empties the memory before the first one runs:
    /// the permission does not ride along on the refused emptying.
    @Test("a permission to empty does not ride along on a refused emptying (keeper)")
    func aPermissionDoesNotCoverALaterRefusedEmptying() async throws {
        let (database, directory) = try database()
        defer { try? FileManager.default.removeItem(at: directory) }
        let memory = ListMemory()
        memory.rows = ["a": ["1"], "b": ["2"]]
        let keeper = RowKeeper<[String]>(database: database, table: .playQueue, label: "PROBE")
        keeper.write(emptying: .refused) { memory.rows }
        await keeper.awaitPendingWrites()
        // Both handed over before the first runs.
        memory.rows.removeValue(forKey: "b")
        keeper.write(emptying: .allowed) { memory.rows }
        memory.rows = [:]
        keeper.write(emptying: .refused) { memory.rows }
        await keeper.awaitPendingWrites()
        let reader = try #require(try database.readerNow())
        let rows = try KeyedRowStore<[String]>.loadNow(table: .playQueue, reader: reader).rows
        #expect(rows["a"] == ["1"], "the refused emptying rode along on the permission: \(rows.keys.sorted())")
    }

    /// What the chain handed to each apply, in order.
    @MainActor private final class Heard { var refusals: [WipeRefusal] = [] }

    /// The narrowing lives in the chain alone: it covers the write that
    /// narrows and the writes queued by then, never one queued later, and a
    /// second narrowing moves the bound forward with its own write.
    @Test("a narrowing applies to its write and those already queued, never to a later one; a second one moves the bound forward")
    func aNarrowingCoversOnlyTheWritesQueuedByThen() async {
        let chain = RowChain<[String: Int]>(label: "PROBE")
        let heard = Heard()
        func write(narrowing: Bool) {
            chain.write(narrowing: narrowing, read: { (nil, 0) }, take: { [:] }, apply: { _, _, refusal in
                heard.refusals.append(refusal)
                return .refused(refusal)
            })
        }
        // Queued together: the first sees the later one, the narrowing one is covered.
        write(narrowing: false)
        write(narrowing: true)
        await chain.awaitPendingWrites()
        // Queued after the narrowing: a suspicion again.
        write(narrowing: false)
        await chain.awaitPendingWrites()
        // A second narrowing covers its own write, and again not the next.
        write(narrowing: true)
        await chain.awaitPendingWrites()
        write(narrowing: false)
        await chain.awaitPendingWrites()
        #expect(heard.refusals == [.laterQueued, .narrowedPermission, .suspected, .narrowedPermission, .suspected],
                "\(heard.refusals)")
        #expect(chain.lastRefusal == .suspected)
    }

    /// A stock held by reference, so the witness sees WHICH value the base holds.
    private final class Stock { let rows: [String]; init(_ rows: [String]) { self.rows = rows } }

    /// An empty diff over known rows says the rows hold the snapshot: the
    /// base becomes it, and the stock before is let go. Left on the older
    /// value, a refresh that changed nothing kept a second whole stock
    /// alive beside the memory. Under an unknown base nothing moves.
    @Test("an empty diff over known rows moves the base to the snapshot, over unknown ones not; skipped moves nothing")
    func anUnchangedWriteLetsTheStockBeforeGo() async {
        let chain = RowChain<Stock>(label: "PROBE")
        let before = Stock(["a"]), same = Stock(["a"])
        chain.started(rows: before, skipped: 0)
        chain.write(read: { (nil, 0) }, take: { same }, apply: { _, _, _ in .unchanged })
        await chain.awaitPendingWrites()
        #expect(chain.base.knownValue === same, "the base still holds the stock before the write")

        let later = Stock(["a"])
        chain.write(read: { (nil, 0) }, take: { later }, apply: { _, _, _ in .skipped })
        await chain.awaitPendingWrites()
        #expect(chain.base.knownValue === same, "a skipped write moved the base")

        let unread = RowChain<Stock>(label: "PROBE")
        unread.started(rows: before, skipped: 1)
        unread.write(read: { (nil, 0) }, take: { same }, apply: { _, _, _ in .unchanged })
        await unread.awaitPendingWrites()
        #expect(unread.base.knownValue == nil, "an empty diff made rows nobody read known")
        #expect(unread.base.removable === before, "the rows read at the start are no longer the ones to remove")
    }

    /// The two stores that diff a whole stock answer an empty diff with
    /// `.unchanged`; `.skipped` stays for rows that could not be opened.
    @Test("the library and the subscriptions report an empty diff as unchanged, not as skipped", .needsTheSources)
    func theStoresSayUnchangedForAnEmptyDiff() throws {
        var codeOf: [String: String] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles()
        where ["PodcastSubscriptions.swift", "LibraryViewModel.swift"].contains(file.lastPathComponent) {
            codeOf[file.lastPathComponent] = SyncContractFenceTests.stripped(try SourceTree.text(file))
        }
        #expect(codeOf.count == 2, "the precondition: the fence read both stores")
        for (name, code) in codeOf {
            #expect(code.components(separatedBy: "return .unchanged").count - 1 == 1, "\(name): the empty diff no longer says unchanged")
            #expect(code.components(separatedBy: "return .skipped").count - 1 == 1, "\(name): a skip beside the one for unopened rows")
        }
    }

    /// A chain's label is the name its lines carry (`save failed`, `wipe
    /// REFUSED`, `start: skipped=`); two stores under one name could not be
    /// told apart in a log.
    @Test("every write chain carries its own name in the log lines", .needsTheSources)
    func everyChainHasItsOwnLabel() throws {
        var labels: [String: [String]] = [:]
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let code = SyncContractFenceTests.stripped(try SourceTree.text(file))
            for match in code.matches(of: #/(?:RowKeeper\(|RowChain<[^>\n]*>\()[^\n]*?label: "([^"]+)"/#) {
                labels[String(match.output.1), default: []].append(file.lastPathComponent)
            }
        }
        #expect(labels.values.reduce(0) { $0 + $1.count } >= 12, "the precondition: the fence read the chains: \(labels)")
        let shared = labels.filter { $0.value.count > 1 }
        #expect(shared.isEmpty, "two chains log under one name: \(shared)")
    }

    /// Whether a write landed before a read looked, held by reference.
    private final class Landed { var yet = false }

    /// The chain's one rule for reading rows beside it: never beside a
    /// write. A reader that reads at once holds while a write is on its
    /// way; a reader that reads off the main actor waits the chain out and
    /// gets nothing when a write was handed over while it read.
    @Test("nobody reads raw rows beside a write: the read waits out the chain and discards itself if one came in the meantime")
    func aReadBesideTheChainWaitsAndDropsWhenOvertaken() async {
        let chain = RowChain<[String: Int]>(label: "PROBE")
        let landed = Landed()
        #expect(chain.mayReadBesideTheChain, "a chain without a write may be read")
        chain.write(read: { (nil, 0) }, take: { ["a": 1] }, apply: { _, _, _ in
            try await Task.sleep(for: .milliseconds(50))
            landed.yet = true
            return .landed
        })
        #expect(!chain.mayReadBesideTheChain, "a write is on its way, yet the rows may be read")
        let afterTheWrite = await chain.readAfterTheChain { landed.yet }
        #expect(afterTheWrite == true, "the read looked before the write landed")
        #expect(chain.mayReadBesideTheChain)
        let overtaken = await chain.readAfterTheChain { () async -> Int in
            chain.write(read: { (nil, 0) }, take: { ["b": 2] }, apply: { _, _, _ in .landed })
            return 1
        }
        #expect(overtaken == nil, "a read that a write overtook was trusted")
        await chain.awaitPendingWrites()
    }

    /// A removal given while rows stood narrows its own write; a write
    /// queued afterwards that is refused empty speaks as a suspicion.
    @Test("in the keeper a narrowed permission covers only its own write")
    func aNarrowedPermissionCoversItsOwnWriteInTheKeeper() async throws {
        let (database, directory) = try database()
        defer { try? FileManager.default.removeItem(at: directory) }
        let memory = ListMemory()
        memory.rows = ["a": ["1"], "b": ["2"]]
        let keeper = RowKeeper<[String]>(database: database, table: .playQueue, label: "PROBE")
        keeper.write(emptying: .refused) { memory.rows }
        await keeper.awaitPendingWrites()
        memory.rows.removeValue(forKey: "b")
        keeper.write(emptying: .allowed) { memory.rows }
        memory.rows = [:]
        await keeper.awaitPendingWrites()
        #expect(keeper.lastRefusal == .narrowedPermission, "the narrowing write: \(String(describing: keeper.lastRefusal))")
        keeper.write(emptying: .refused) { memory.rows }
        await keeper.awaitPendingWrites()
        #expect(keeper.lastRefusal == .suspected, "a later write rode on the narrowing: \(String(describing: keeper.lastRefusal))")
    }

    @Test("outside the chain nobody holds a narrowing as state", .needsTheSources)
    func noStoreKeepsANarrowingOfItsOwn() throws {
        let sources = SourceTree.root.appendingPathComponent("Sources")
        let files = SourceTree.files(under: sources).filter { $0.pathExtension == "swift" }
        #expect(files.contains { $0.lastPathComponent == "RowChain.swift" }, "the fence read the sources")
        let keepers = try files.filter { $0.lastPathComponent != "RowChain.swift" }.filter {
            SyncContractFenceTests.stripped(try SourceTree.text($0)).contains(Self.storedNarrowing)
        }.map(\.lastPathComponent)
        #expect(keepers.isEmpty, "a narrowing kept outside the chain: \(keepers.sorted())")
        // Calibration: the form as it stood, and the chain's call is no state.
        #expect("    private var narrowedPermission = false".contains(Self.storedNarrowing))
        #expect(!"chain.write(narrowing: requested == .allowed".contains(Self.storedNarrowing))
        #expect(!"private var narrowedServer: MusicSourceRule.Server? {".contains(Self.storedNarrowing))
    }

    /// A stored flag or bound named after a narrowing; a computed value of
    /// another kind (the search's narrowed server) is no permission.
    nonisolated static var storedNarrowing: Regex<Substring> { #/\bvar\s+narrowed\w*\s*(?:=|:\s*(?:Bool|Int)\b)/# }

    /// Rows with one row nobody can read: the start read leaves the base
    /// unknown with the rows it read.
    private func keeperOverUnreadableRows() async throws -> (RowKeeper<Int>, MaerDatabase, URL) {
        let (database, directory) = try database()
        let store = try await KeyedRowStore<Int>(connection: try database.connection(), table: .statsDay)
        try await store.replaceAll(["gone": 1, "kept": 2])
        _ = try await database.connection().run("INSERT INTO stats_day (key, payload) VALUES (?, ?)",
                                                [.text("foreign"), .blob(Data("spaeter".utf8))])
        let keeper = RowKeeper<Int>(database: database, table: .statsDay, label: "PROBE")
        #expect(keeper.startNow() == ["gone": 1, "kept": 2], "the precondition: two rows read")
        #expect(keeper.base.plan == .removeSeen, "the precondition: one row unread, the base unknown")
        return (keeper, database, directory)
    }

    private func rows(_ database: MaerDatabase) throws -> KeyedRowStore<Int>.Load {
        try KeyedRowStore<Int>.loadNow(table: .statsDay, reader: try #require(try database.readerNow()))
    }

    @Test("with an unknown base the keeper removes a read row that is missing and leaves the unread one in place")
    func aReadRowThatIsGoneLeavesTheRows() async throws {
        let (keeper, database, directory) = try await keeperOverUnreadableRows()
        defer { try? FileManager.default.removeItem(at: directory) }
        keeper.write(emptying: .refused) { ["kept": 3] }
        await keeper.awaitPendingWrites()
        let after = try rows(database)
        #expect(after.rows == ["kept": 3], "rows: \(after.rows)")
        #expect(after.skipped == 1, "the row nobody could read was buried")
    }

    @Test("a start that could not read a row stays incomplete, even after a landed write")
    func aStartThatMissedARowStaysIncomplete() async throws {
        let (keeper, database, directory) = try await keeperOverUnreadableRows()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(keeper.startIncomplete && !keeper.startReadFailed,
                "a row that did not decode is a start that missed a row, and no failed read")
        keeper.write(emptying: .refused) { ["kept": 3] }
        await keeper.awaitPendingWrites()
        #expect(try rows(database).skipped == 1, "the precondition: the unread row is still in the table")
        #expect(keeper.startIncomplete, "a landed write took the unread row for read")
        // A start that read every row is complete.
        let (whole, wholeDirectory) = try self.database()
        defer { try? FileManager.default.removeItem(at: wholeDirectory) }
        try await KeyedRowStore<Int>(connection: try whole.connection(), table: .statsDay).replaceAll(["a": 1])
        let complete = RowKeeper<Int>(database: whole, table: .statsDay, label: "PROBE")
        #expect(complete.startNow() == ["a": 1] && !complete.startIncomplete)
    }

    @Test("an empty snapshot without intent removes nothing in the keeper, with intent the read rows")
    func anEmptySnapshotWithoutIntentLeavesTheRows() async throws {
        let (keeper, database, directory) = try await keeperOverUnreadableRows()
        defer { try? FileManager.default.removeItem(at: directory) }
        keeper.write(emptying: .refused) { [:] }
        await keeper.awaitPendingWrites()
        #expect(try rows(database).rows == ["gone": 1, "kept": 2], "an empty snapshot without intent removed rows")
        keeper.write(emptying: .allowed) { [:] }
        await keeper.awaitPendingWrites()
        let after = try rows(database)
        #expect(after.rows.isEmpty && after.skipped == 1, "intended: the read rows leave, the unread one stays")
    }

    // MARK: - Over rows the start could not read

    /// A table whose columns are not `key` and `payload`: the start read
    /// fails as a whole, as a read error does, and the file is no fresh
    /// install.
    private func unreadable(_ table: String, in database: MaerDatabase) async throws {
        let connection = try database.connection()
        try await connection.execute("CREATE TABLE \(table) (other TEXT)")
        try await connection.execute("INSERT INTO \(table) (other) VALUES ('x')")
        _ = try await connection.checkpoint()
    }

    /// The table readable again, with the given rows.
    private func healed<Value: Codable & Equatable & Sendable>(_ table: KeyedRowStore<Value>.Table, rows: [String: Value],
                                                               in database: MaerDatabase) async throws {
        let connection = try database.connection()
        try await connection.execute("DROP TABLE \(table.rawValue)")
        let store = try await KeyedRowStore<Value>(connection: connection, table: table)
        _ = try await store.apply(previous: [:], current: rows)
    }

    private final class Memory {
        var rows: [String: Int] = [:]
        var adopted: [[String: Int]] = []
    }

    @Test("over unread rows the keeper does not write; once read the store takes them up, then it writes")
    func aWriteOverUnreadRowsReadsFirst() async throws {
        let (database, directory) = try database()
        defer { try? FileManager.default.removeItem(at: directory) }
        try await unreadable("stats_day", in: database)
        let keeper = RowKeeper<Int>(database: database, table: .statsDay, label: "WITNESS")
        #expect(keeper.startNow() == nil)
        #expect(keeper.startReadFailed, "the precondition: the start read failed")
        let memory = Memory()
        memory.rows = ["run": 5]
        keeper.adopt = { read in
            memory.adopted.append(read)
            memory.rows = RowKeeper.union(read: read, run: memory.rows)
        }
        keeper.write(emptying: .refused) { memory.rows }
        await keeper.awaitPendingWrites()
        #expect(keeper.startReadFailed && memory.adopted.isEmpty, "a write went over rows nobody could read")

        try await healed(.statsDay, rows: ["read": 3, "run": 1], in: database)
        keeper.write(emptying: .refused) { memory.rows }
        await keeper.awaitPendingWrites()
        #expect(memory.adopted == [["read": 3, "run": 1]], "the store did not take the rows read")
        #expect(memory.rows == ["read": 3, "run": 5], "the run wins per key, the read rows join")
        #expect(try rows(database).rows == ["read": 3, "run": 5], "the rows hold the memory after the adoption")
        #expect(!keeper.startReadFailed, "a read that succeeded ends the mark")
    }

    @Test("a keeper without an adoption holds every write over unread rows")
    func aKeeperWithoutAdoptionHolds() async throws {
        let (database, directory) = try database()
        defer { try? FileManager.default.removeItem(at: directory) }
        try await unreadable("stats_day", in: database)
        let keeper = RowKeeper<Int>(database: database, table: .statsDay, label: "WITNESS")
        _ = keeper.startNow()
        try await healed(.statsDay, rows: ["read": 3], in: database)
        keeper.write(emptying: .refused) { ["run": 5] }
        await keeper.awaitPendingWrites()
        #expect(try rows(database).rows == ["read": 3], "a keeper without its store's rule wrote over the rows")
        #expect(keeper.startReadFailed)
    }

    /// A store gone before its write ran: the write takes nothing and writes
    /// nothing (the chain says so in a line), and the base stays.
    @Test("a store that is gone before its write: nothing is written, the base stays")
    func aStoreGoneBeforeItsWriteWritesNothing() async throws {
        let (database, directory) = try database()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try await KeyedRowStore<Int>(connection: try database.connection(), table: .statsDay)
        _ = try await store.apply(previous: [:], current: ["kept": 1])
        let keeper = RowKeeper<Int>(database: database, table: .statsDay, label: "WITNESS")
        #expect(keeper.startNow() == ["kept": 1], "the precondition: the row read")
        keeper.write(emptying: .allowed) { nil }
        await keeper.awaitPendingWrites()
        #expect(try rows(database).rows == ["kept": 1], "a write without a store changed the rows")
        #expect(keeper.base.knownValue == ["kept": 1], "the base moved without a write")
    }

    /// Two writes queued in one go before the adoption, the rows readable by
    /// then: the second write takes the memory after the adoption, so no row
    /// the first one read leaves.
    @Test("two writes in one go before the adoption: the second removes no read row")
    func aWriteQueuedBeforeTheAdoptionKeepsTheReadRows() async throws {
        let (database, directory) = try database()
        defer { try? FileManager.default.removeItem(at: directory) }
        try await unreadable("stats_day", in: database)
        let keeper = RowKeeper<Int>(database: database, table: .statsDay, label: "WITNESS")
        _ = keeper.startNow()
        let memory = Memory()
        keeper.adopt = { read in memory.rows = RowKeeper.union(read: read, run: memory.rows) }
        try await healed(.statsDay, rows: ["read": 3], in: database)
        memory.rows["first"] = 1
        keeper.write(emptying: .refused) { memory.rows }
        memory.rows["second"] = 2
        keeper.write(emptying: .refused) { memory.rows }
        await keeper.awaitPendingWrites()
        let after = try rows(database).rows
        #expect(after == ["read": 3, "first": 1, "second": 2], "a write queued before the adoption removed rows it read: \(after)")
    }

    /// The positions that never reached the server, after a failed start:
    /// what this run queues waits until the rows are read, and then both
    /// stay, in memory and in the rows.
    @Test("the sync queue after a failed start: once read, the old entries stay beside the new ones")
    func theSyncQueueKeepsTheEntriesItCouldNotRead() async throws {
        let (database, directory) = try database()
        defer { try? FileManager.default.removeItem(at: directory) }
        try await unreadable("pending_sync", in: database)
        let storage = SyncQueueRowStorage(database: database)
        #expect(storage.startReadFailed, "the precondition: the start read failed")
        let queue = SyncQueue(storage: storage)
        await queue.enqueue(itemId: "new", currentTime: 10, duration: 100, isFinished: false)
        // Its write runs before the table is made readable, and holds; left
        // running it could read the fresh empty table before the old row was
        // put in, take that as the rows, and nobody would read them again.
        await storage.awaitPendingWrites()
        #expect(storage.startReadFailed, "the precondition: the first write held over the unread rows")
        try await healed(.pendingSync, rows: ["old": SyncQueue.PendingUpdate(currentTime: 50, duration: 100,
                                                                             isFinished: false, queuedAt: 1_000)],
                         in: database)
        await queue.enqueue(itemId: "newer", currentTime: 20, duration: 100, isFinished: false)
        await storage.awaitPendingWrites()
        #expect(Set(storage.load().keys) == ["old", "new", "newer"], "memory: \(storage.load().keys.sorted())")
        let reader = try #require(try database.readerNow())
        let rows = try KeyedRowStore<SyncQueue.PendingUpdate>.loadNow(table: .pendingSync, reader: reader).rows
        #expect(Set(rows.keys) == ["old", "new", "newer"], "rows: \(rows.keys.sorted())")
    }

    /// The adoption of each store with rows of many keys, after a failed
    /// start: the rows read stand in memory and on disk after the next
    /// write, whichever write it is (here: a delete of nothing, a check).
    @Test("Downloads and sync history take up the read rows after a failed start")
    func eachStoreAdoptsTheRowsItRead() async throws {
        let (database, directory) = try database()
        defer { try? FileManager.default.removeItem(at: directory) }
        for table in ["download_meta", "sync_history", "sync_last_checked"] {
            try await unreadable(table, in: database)
        }
        let downloads = DownloadManager(documents: directory, database: database)
        await downloads.ensureScanned()
        let history = SyncHistoryStore(database: database)

        let mark = NavidromeRekeyTests.detail("sub:album:read", songs: ["s"])
        try await healed(.downloadMeta, rows: [mark.id: mark], in: database)
        let ring = SyncHistory.entry(service: .gpodder, direction: .up, counters: [], duration: 1, deviceId: "read")
        try await healed(.syncHistory, rows: [ring.id.uuidString: ring], in: database)
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        try await healed(.syncLastChecked, rows: ["gpodder": stamp], in: database)

        downloads.deleteDownload(itemId: "sub:album:none")
        history.append(SyncHistory.entry(service: .music, direction: .down, counters: [], duration: 1, deviceId: "run"))
        await downloads.awaitPendingWrites()
        await history.awaitPendingWrites()

        let reader = try #require(try database.readerNow())
        #expect(try KeyedRowStore<LibraryItemDetail>.loadNow(table: .downloadMeta, reader: reader).rows[mark.id] != nil,
                "the download mark nobody read left the rows")
        #expect(history.entries.contains { $0.id == ring.id } && history.entries.count == 2, "ring: \(history.entries.count)")
        #expect(history.lastChecked["gpodder"] == stamp, "the stamp read is not in memory")
        #expect(try KeyedRowStore<SyncHistoryEntry>.loadNow(table: .syncHistory, reader: reader).rows.count == 2)
    }

    /// Every keeper and every chain a store builds itself has the store's
    /// adoption: one without it holds every write over unread rows for good.
    @Test("every keeper and every own chain in the sources has the adoption of its store", .needsTheSources)
    func everyKeeperHasItsAdoption() throws {
        let sources = SourceTree.root.appendingPathComponent("Sources")
        let files = SourceTree.files(under: sources)
            .filter { $0.pathExtension == "swift" && !["RowKeeper.swift", "RowChain.swift"].contains($0.lastPathComponent) }
        var built = 0
        for file in files {
            let code = SyncContractFenceTests.stripped(try SourceTree.text(file))
            let here = ConcurrencyFenceTests.sites(of: "RowKeeper(database:", in: code)
                + code.matches(of: #/RowChain(<[^\n(]*>)?\(label:/#).count
            let adopted = ConcurrencyFenceTests.sites(of: ".adopt = {", in: code)
            #expect(here == adopted, "\(file.lastPathComponent): \(here) keepers and chains, \(adopted) adoptions")
            built += here
        }
        // Fourteen keepers since the place of an estimated work
        // (`EstimatedPlace`); three chains since the totals took the chain.
        #expect(built == 17, "fourteen keepers and three chains of their own counted: \(built)")
    }

    /// The mechanism "read first over unread rows, adopt, then write" stands
    /// in one place, the chain; no store holds a copy of it (where it stood
    /// twice, one fault stood twice). The totals write on the chain with a
    /// read of their own: their rows are counters, and a read rebuilds them from the rows
    /// plus what the run counted (`ListeningStatsSync.rebuilt`).
    ///
    /// Held at the form, not at a log text: a base from a read
    /// (`RowBase.afterLoad`) is reckoned in the chain, by the totals, and by
    /// the podcast rows, whose start reads in stages and hands the base it
    /// reckoned to its chain (`started(base:skipped:)`). Both ways of a start
    /// say rows that did not decode in the one line of the chain.
    @Test("the mechanism read, adopt, write stands in one place", .needsTheSources)
    func theMechanismStandsInOnePlace() throws {
        let sources = SourceTree.root.appendingPathComponent("Sources")
        let files = SourceTree.files(under: sources).filter { $0.pathExtension == "swift" }
        #expect(files.contains { $0.lastPathComponent == "RowChain.swift" }, "the fence read the sources")
        var reckoning: [String] = []
        var ownChains: [String] = []
        var statsCode = ""
        var chainCode = ""
        for file in files {
            let code = SyncContractFenceTests.stripped(try SourceTree.text(file))
            if code.contains("RowBase.afterLoad(") { reckoning.append(file.lastPathComponent) }
            if !file.path.contains("/Sources/Storage/"),
               code.contains(#/pending\w*Write = Task/#) { ownChains.append(file.lastPathComponent) }
            if file.lastPathComponent == "ListeningStats.swift" { statsCode = code }
            if file.lastPathComponent == "RowChain.swift" { chainCode = code }
        }
        for head in ["func started(rows: Snapshot?, skipped: Int)", "func started(base: RowBase<Snapshot>, skipped: Int)"] {
            #expect(functionBody(of: head, in: chainCode)?.contains("logSkippedStart(") == true,
                    "a start without the chain's line for rows that did not decode: \(head)")
        }
        #expect(Set(reckoning) == ["RowChain.swift", "ListeningStats.swift", "PodcastSubscriptions.swift"],
                "a base from a read reckoned in a second place: \(reckoning.sorted())")
        // A write chain of its own outside the storage layer: only the
        // stand carrier, which writes to a carrier, not to rows. The totals
        // write on the one chain (their rebuild is their read), which the
        // app's two ends wait for.
        #expect(Set(ownChains) == ["StandCarrier.swift"], "a chain of its own: \(ownChains.sorted())")
        #expect(statsCode.contains("RowChain<ListeningStatsData>(label:"), "the totals do not write on the one chain")
    }

    /// The rows a hand-over carries (`also`) went only
    /// with the one write that carried them; when it did not land, the
    /// next write went without them, and the mark landed beside it.
    @Test("rows carried by a write that did not land go with the next write")
    func carriedRowsGoWithTheNextWrite() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("keeper-carry-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path)
        let keeper = RowKeeper<[String]>(database: database, table: .playQueue, label: "PROBE-CARRY")
        let carried = keeper.carriedRows(leaving: [:], coming: ["raw": try JSONEncoder().encode(["r"])], kept: [])
        keeper.write(emptying: .allowed, also: carried) { ["k": ["a"]] }
        await keeper.awaitPendingWrites()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        keeper.write(emptying: .refused) { ["k": ["a", "b"]] }
        await keeper.awaitPendingWrites()
        let reader = try #require(try database.readerNow())
        let read = try KeyedRowStore<[String]>.loadNow(table: .playQueue, reader: reader)
        #expect(read.rows["k"] == ["a", "b"], "the precondition: the second write landed")
        #expect(read.rows["raw"] == ["r"], "the carried row went with the write that did not land")
    }

    /// A write held because the rows did not read ended
    /// with nothing queued; only a later write took the memory along.
    @Test("a write held over unread rows goes again when the chain is next awaited, without a second write")
    func aHeldWriteGoesAgain() async throws {
        let (database, directory) = try database()
        defer { try? FileManager.default.removeItem(at: directory) }
        try await unreadable("stats_day", in: database)
        let keeper = RowKeeper<Int>(database: database, table: .statsDay, label: "WITNESS-HELD")
        #expect(keeper.startNow() == nil && keeper.startReadFailed, "the precondition: the start read failed")
        let memory = Memory()
        memory.rows = ["run": 5]
        keeper.adopt = { read in memory.rows = RowKeeper.union(read: read, run: memory.rows) }
        keeper.write(emptying: .refused) { memory.rows }
        await keeper.awaitPendingWrites()
        try await healed(.statsDay, rows: ["read": 3], in: database)
        await keeper.awaitPendingWrites()
        #expect(try rows(database).rows == ["read": 3, "run": 5], "the held write was not taken again")
    }
}
#endif
