// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// Raw local listening stats: seconds per calendar day ("yyyy-MM-dd", local
/// time zone). Deliberately simple. JSON in Documents.
nonisolated struct ListeningStatsData: Codable, Equatable {
    var secondsPerDay: [String: Int] = [:]
    /// The same seconds, seen per ITEM. A DIMENSION of the day pot, never a
    /// second count: both are fed by the one tick, so the item sums can only
    /// ever be a subset of the day sums (a tick without a known id lands in the
    /// day pot alone). Anything else would be two truths for one question.
    var secondsPerItem: [String: Int] = [:]

    init(secondsPerDay: [String: Int] = [:], secondsPerItem: [String: Int] = [:]) {
        self.secondsPerDay = secondsPerDay
        self.secondsPerItem = secondsPerItem
    }

    /// Hand-written, and the reason is a trap rather than a preference: the
    /// SYNTHESISED decoder requires every key, and a property default does not
    /// make one optional. Adding a field to a stored type is therefore a silent
    /// migration. The file already on disk would stop decoding, the store
    /// would fall back to empty, and every existing history would be gone
    /// without an error anywhere. A missing field means "this pot did not exist
    /// yet", which is empty, not undecodable.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        secondsPerDay = try container.decodeIfPresent([String: Int].self, forKey: .secondsPerDay) ?? [:]
        secondsPerItem = try container.decodeIfPresent([String: Int].self, forKey: .secondsPerItem) ?? [:]
    }
}

/// The device id the statistics write under, and the step when another
/// device writes under it: the app's answer from the sync history's holder
/// (`StatsDeviceIds.live`), a witness's of its own.
@MainActor
struct StatsDeviceIds {
    /// The lasting device id, nil while the keychain does not give it out.
    var lasting: () -> String?
    /// Gives the shared id up; false when the fresh one was not saved.
    var leave: () -> Bool
}

/// Records listening time (1-second ticks from the player time observer) and
/// answers the stats page's questions. Disk writes throttled and in the
/// background. Ticking must cost nothing.
@MainActor
final class ListeningStatsStore: ObservableObject {
    static let shared = AccessFollowers.enrolled(ListeningStatsStore(
        identity: { AccessFollowers.identity }, shelf: MaerDatabase.restingShelf))

    /// THIS device's numbers. The file on disk. Every question about totals
    /// goes through `data` below, which adds the other devices.
    @Published private(set) var ownData: ListeningStatsData

    /// What the surfaces read: this device plus every other device's published
    /// pot. Summed on READ, never on write: a change only drops the sum, and
    /// the next read merges again. The tick adds a second every second;
    /// merging every pot on each of them, read or not, was the work.
    var data: ListeningStatsData {
        if let composed { return composed }
        let merged = compose()
        composed = merged
        return merged
    }
    private var composed: ListeningStatsData?

    /// Other devices' pots as last seen. Refreshed when the carrier reports
    /// a change; kept as a value so a read never touches the store.
    private var foreign: [String: ListeningStatsData] = [:]

    /// The transport of the pots. The store reads and publishes through it
    /// and does not know where the pots travel; the carrier's ceiling
    /// shapes only what is published (`ListeningStatsSync.publishable`),
    /// never the file.
    private var carrier: any StatsCarrier
    private var generation = CarrierGeneration()

    private var lastSaveAt: TimeInterval = 0
    /// One table of the totals (day to seconds, item to seconds).
    typealias StatsTable = KeyedRowStore<Int>
    /// The two pots as rows (day to seconds, item to seconds).
    /// The one opening of the rows: every caller awaits the same task.
    private var rowsOpening: Task<(StatsTable, StatsTable)?, Never>?
    /// What the rows hold, as far as this run knows: the last LANDED write
    /// or the start read. Advances only when a write landed; a start read
    /// that could not read every row leaves it unknown, and then no write
    /// removes a row nobody read. Held by the chain.
    private var rowBase: RowBase<ListeningStatsData> { rowChain.base }
    /// The writes of the totals, in order, on the one chain of every row
    /// store (`RowChain`): a write over a table that stays unread holds and
    /// goes again when the chain is next awaited. Before, the totals kept a
    /// chain of their own, and a held save ended with nothing queued.
    private lazy var rowChain: RowChain<ListeningStatsData> = {
        let chain = RowChain<ListeningStatsData>(label: "STATS")
        // The read rebuilds the stock itself (`rowsReadForWrite`): it must
        // tell the two tables apart, so the adoption has nothing left to do.
        chain.adopt = { _ in }
        return chain
    }()
    /// The own pot taken back over rows nobody could read: it counts in
    /// what is shown and published; when the rows are read it is the part
    /// of the stock that is NOT this run's counting (`rowsReadForWrite`).
    private var potHeld: ListeningStatsData?

    /// The database the rows live in; a witness hands in a file of its own.
    private let database: MaerDatabase
    /// Which table the start could not read at all. While one is unread no
    /// write goes: its rows may hold more than anything this run knows, and
    /// a write replaces a row's value whole (`rowsReadForWrite`).
    private var unreadDays = false
    private var unreadItems = false
    /// Whether the start missed rows: a table it could not read, or rows that
    /// did not decode in this build. A write does not clear it, only a read
    /// of both tables that sees every row (the move names it, `rekeyItems`).
    private(set) var startMissedRows = false
    /// The two tables as one read leaves them (nil = could not be read).
    typealias Loads = (days: StatsTable.Load?, items: StatsTable.Load?)
    /// What the start read of each table found, kept while another table is
    /// unread: a table the start read is not read again, since nothing is
    /// written while one is unread and its rows are what the start found.
    private var readAtStart: Loads = (nil, nil)
    /// The read again that runs, so a second caller awaits it.
    private var rereading: Task<Loads, Never>?
    /// Whether a write is held because a table stays unread: this run's
    /// listening is then in memory only, and gone when the process ends. The
    /// statistics page says so while it holds.
    @Published private(set) var rowsHeld = false
    /// The sync history, where the person reads that a write is held; one
    /// entry per run (`heldNoted`).
    private let history: any SyncHistoryStoring
    private var heldNoted = false

    /// The carrier is chosen at start-up and again when the access changes
    /// (`follow`); a witness hands in a recording one, and a short
    /// `firstStandLimit` for a carrier that never delivers, and the device
    /// ids (`StatsDeviceIds`).
    convenience init(carrier: any StatsCarrier = StatsCarriers.make(), database: MaerDatabase = .shared,
                     history: any SyncHistoryStoring = SyncHistoryStore.shared,
                     identity: @escaping () -> String? = { nil }, shelf: RestingShelf? = nil,
                     firstStandLimit: Duration = ListeningStatsStore.firstStandLimit,
                     planLimit: @escaping LimitPlanner = ListeningStatsStore.sleepThenRun,
                     deviceIds: StatsDeviceIds = .live) {
        self.init(carrier: carrier, database: database, history: history, startReadFails: false,
                  identity: identity, shelf: shelf, firstStandLimit: firstStandLimit, planLimit: planLimit,
                  deviceIds: deviceIds)
    }

    /// Plans a call after a duration; a witness hands in one it moves on itself.
    typealias LimitPlanner = (Duration, @escaping @MainActor () -> Void) -> Void

    /// The planner of the app: the call after the duration on the main actor.
    nonisolated static func sleepThenRun(_ duration: Duration, _ run: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            await WaitLimit.pause(duration)
            run()
        }
    }

    private init(carrier: any StatsCarrier, database: MaerDatabase, history: any SyncHistoryStoring, startReadFails: Bool,
                 identity: @escaping () -> String? = { nil }, shelf: RestingShelf? = nil,
                 firstStandLimit: Duration = ListeningStatsStore.firstStandLimit,
                 planLimit: @escaping LimitPlanner = ListeningStatsStore.sleepThenRun,
                 deviceIds: StatsDeviceIds = .live) {
        self.planLimit = planLimit
        self.carrier = carrier
        self.database = database
        self.history = history
        self.identity = identity
        self.shelf = shelf
        self.firstStandWait = firstStandLimit
        self.deviceIds = deviceIds
        // The ledger is the shelf's; an unreadable one holds every hand-over
        // and publish, since without it the device's whole history would
        // count as the account's.
        var loadedLedger = Ledger()
        var loadedFormer: (owner: String, value: FormerPots?) = (Self.ledgerOwner, nil)
        var ledgerFailed = false
        do {
            loadedLedger = try shelf?.rest(Ledger.self, of: Self.ledgerFamily, owner: Self.ledgerOwner) ?? Ledger()
            loadedFormer = try shelf?.note(FormerPots.self, of: Self.formerFamily, beside: Self.shelfFamily,
                                           nobody: Self.ledgerOwner) ?? loadedFormer
        } catch {
            ledgerFailed = true
            ledgerUnread = true
            Logger.library.error("STATS ledger unreadable reason=\(String(describing: error), privacy: .public)")
        }
        ledger = loadedLedger
        let brought = loadedFormer.value ?? FormerPots()
        (formerOwner, former) = (loadedFormer.owner, brought)
        // Rows first, synchronously through a reader (the init is
        // synchronous by contract: the first tick must find its pot).
        let started = Date()
        let (days, items) = startReadFails ? (nil, nil) : Self.readTables(database)
        let (loaded, base) = Self.startBase(days: days, items: items)
        let stock = loaded ?? ListeningStatsData()
        ownData = stock
        stockBeforeId = stock
        // What is shown is the holding account's part from the first read,
        // by the rule of `ownerPot`: nothing of this device's while the
        // ledger is unread.
        composed = ListeningStatsSync.merged(
            local: brought.own(of: Self.accountPart(device: stock, ledger: loadedLedger, unread: ledgerFailed)),
            ownDeviceId: "", foreign: brought.pots)
        if case .unknown = base { startMissedRows = true } else { startMissedRows = false }
        unreadDays = days == nil
        unreadItems = items == nil
        if unreadDays || unreadItems {
            readAtStart = (days, items)
            rowChain.startReadFailed(base: base, reason: "unread days=\(unreadDays) items=\(unreadItems)")
        } else {
            rowChain.started(base: base, skipped: 0)
        }
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        // The base and its plan: rows that did not decode leave the base
        // unknown, as a later read line says too; the plan alone reads the
        // same for a fresh table and one nobody could read.
        Logger.library.notice("STATS start: days=\(stock.secondsPerDay.count) items=\(stock.secondsPerItem.count) base=\(base.basis, privacy: .public) plan=\(String(describing: base.plan), privacy: .public) ms=\(ms)")
        readTodayAgainOnANewDay()
    }

    #if DEBUG
    /// Test seam: a start whose read of both tables failed, over a database
    /// whose rows a later read finds.
    static func testFailingStart(carrier: any StatsCarrier, database: MaerDatabase,
                                 history: any SyncHistoryStoring) -> ListeningStatsStore {
        ListeningStatsStore(carrier: carrier, database: database, history: history, startReadFails: true)
    }
    #endif

    /// Today is another day after midnight and in another time zone, and a
    /// page drawn before says the old one until something else changes.
    private func readTodayAgainOnANewDay() {
        for change in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(forName: change, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.objectWillChange.send() }
            }
        }
    }

    /// The asked tables, each read on its own: a table that cannot be read
    /// leaves the other one's rows standing (nil = could not be read or
    /// not asked). Synchronous and off any actor, for the start and for the
    /// read again off the main actor.
    nonisolated private static func readTables(_ database: MaerDatabase,
                                               days readDays: Bool = true, items readItems: Bool = true) -> Loads {
        var days, items: StatsTable.Load?
        do {
            if let reader = try database.readerNow() {
                if readDays {
                    do {
                        days = try StatsTable.loadNow(table: .statsDay, reader: reader)
                    } catch {
                        Logger.library.error("STATS rows read failed table=days reason=\(String(describing: error), privacy: .public) base=unknown")
                    }
                }
                if readItems {
                    do {
                        items = try StatsTable.loadNow(table: .statsItem, reader: reader)
                    } catch {
                        Logger.library.error("STATS rows read failed table=items reason=\(String(describing: error), privacy: .public) base=unknown")
                    }
                }
            } else {
                // No file yet is a fresh install: nothing to read.
                if readDays { days = StatsTable.Load(rows: [:], skipped: 0) }
                if readItems { items = StatsTable.Load(rows: [:], skipped: 0) }
            }
        } catch {
            Logger.library.error("STATS rows read failed reason=\(String(describing: error), privacy: .public) base=unknown")
        }
        return (days, items)
    }

    /// The stock and the base the start leaves, from the two tables read on
    /// their own (nil = the table could not be read). A table that could
    /// not be read makes the rows unknown, and the store starts with what
    /// the other one held, which is also what a write may remove; rows that
    /// did not decode make them unknown with what did; nothing read and
    /// nothing skipped is fresh.
    nonisolated static func startBase(days: StatsTable.Load?, items: StatsTable.Load?)
    -> (stock: ListeningStatsData?, base: RowBase<ListeningStatsData>) {
        let stock = ListeningStatsData(secondsPerDay: days?.rows ?? [:], secondsPerItem: items?.rows ?? [:])
        let read = !stock.secondsPerDay.isEmpty || !stock.secondsPerItem.isEmpty
        guard let days, let items else {
            return (read ? stock : nil, .unknown(seen: read ? stock : nil))
        }
        let skipped = days.skipped + items.skipped
        guard read || skipped > 0 else { return (nil, .fresh) }
        return (stock, RowBase.afterLoad(rows: stock, skipped: skipped))
    }

    private func openRows() async -> (StatsTable, StatsTable)? {
        if let rowsOpening { return await rowsOpening.value }
        let opening = Task<(StatsTable, StatsTable)?, Never> {
            do {
                let connection = try self.database.connection()
                let days = try await StatsTable(connection: connection, table: .statsDay)
                let items = try await StatsTable(connection: connection, table: .statsItem)
                return (days, items)
            } catch {
                Logger.library.error("STATS rows open failed reason=\(String(describing: error), privacy: .public)")
                return nil
            }
        }
        rowsOpening = opening
        let rows = await opening.value
        // A failed opening is given up: the next save asks anew instead of
        // being answered from this task for the rest of the run.
        if rows == nil { rowsOpening = nil }
        return rows
    }

    /// The last handed-over write (tests, the app's two ends).
    func awaitPendingWrites() async {
        await rowChain.awaitPendingWrites()
    }

    /// Moves nothing: the existing local file IS this device's pot, so nothing
    /// has to move and nothing can be lost on the way. The one-time step is
    /// only that the file gets PUBLISHED, which `start()` does.
    ///
    /// The other direction is the one that needs care: a device whose rows
    /// could not be read at all (a fresh file after a reset, a read that
    /// failed as a whole) but whose pot still stands in iCloud merges its own
    /// numbers back instead of starting at zero (`adoptedOwnPot`). A table
    /// that was read is never replaced by the pot, which is only a part of
    /// it; a second run changes nothing because the rows are then known.
    /// Only a fresh file takes the pot as a write; over rows that could not
    /// be read the pot is shown and published, and nothing is written until
    /// the rows are read (`rowsReadForWrite`), since they may hold more.
    func start() {
        // With the sync off too: what is counted from here on is counted
        // under the id of now.
        asksOnceMoreAfterABackup()
        settlesTheDeviceId()
        guard AppStorageKeys.syncAcrossDevicesEnabled else {
            // Switched off while the app runs: the other devices leave the
            // sums now, as they are missing after the next start.
            if didStart { cloudChanged() }
            return
        }
        guard !didStart else { publish(); cloudChanged(); return }
        didStart = true
        // The lasting device id arriving in this process: the own pot from
        // before stops counting as foreign, and a held publish may go.
        NotificationCenter.default.addObserver(forName: SyncHistoryStore.deviceIdArrived, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cloudChanged() }
        }
        startCarrier(by: "start")
    }

    /// The start of a carrier, at the cold start and when the store takes
    /// another carrier while it runs: the same steps both times. A start
    /// without the lasting device id holds like a start without rows, so
    /// nothing is taken back or published under an id for this process.
    private func startCarrier(by caller: String) {
        Logger.library.notice("STATS carrier=\(self.carrier.name, privacy: .public) by=\(caller, privacy: .public)")
        carrier.start(onChange: generation.guarded({ [weak self] in self?.generation }) { [weak self] in
            self?.cloudChanged()
        })
        // What the limit let out was never read against this carrier.
        if endedAtLimit {
            endedAtLimit = false
            potMet = false
        }
        if ListeningStatsSync.waitsForFirstStand(takesBack: ListeningStatsSync.takesOwnPotBack(rowBase) || owesPot,
                                                 delivered: carrier.hasDeliveredFirst)
            || lastingDeviceId() == nil {
            holdForFirstStand()
        } else {
            // A hold begun for the carrier before ends here: left standing,
            // the publish below would end it and take the pot a second time.
            firstStandUntil = nil
            heldStartAddsPot = false
            adoptOwnPot(asFreshStart: addsOwedPot)
        }
        publish()
        cloudChanged()
    }

    /// The lasting device id and the step when another device writes
    /// under it.
    private let deviceIds: StatsDeviceIds
    /// The lasting device id, nil while the keychain does not give it out.
    private func lastingDeviceId() -> String? { deviceIds.lasting() }
    /// The id that tells own pots from foreign ones: the lasting one, before
    /// it the one the rows are counted under, else an id for this process.
    private var ownDeviceId: String { lastingDeviceId() ?? former.countedUnder ?? SyncHistoryStore.deviceId }
    /// The pot the carrier held under the lasting id at the last reading
    /// in this process, with the carrier and the owner it was read under:
    /// what another device's writing grows from. A reading under another
    /// carrier or another owner is no such base, so the first reading
    /// after a change of either never counts as growth.
    private var ownPotSeen: (pot: ListeningStatsData, carrier: Int, owner: String?)?

    /// The account's seconds per title under the ids the Navidrome move
    /// replaced: an echo of an own pot from before the move names them, and
    /// it is no other device's. Kept for this process, as `ownPotSeen` is.
    private var secondsBeforeMove: [String: Int] = [:]

    /// Another device writes under this device's id
    /// (`ListeningStatsSync.anotherDeviceWrites`): this device takes a fresh
    /// id from the next start and writes nothing under the shared one
    /// before. The pot under it stays: it is the other device's.
    private func noteOwnPot(_ pots: [String: ListeningStatsData]) {
        guard firstStandUntil == nil, let lasting = lastingDeviceId(), let observed = pots[lasting] else { return }
        let carrierNow = generation.current
        let ownerNow = identity()
        let previous = ownPotSeen.flatMap { $0.carrier == carrierNow && $0.owner == ownerNow ? $0.pot : nil }
        defer { ownPotSeen = (observed, carrierNow, ownerNow) }
        var own = ownerPot
        own.secondsPerItem.merge(secondsBeforeMove, uniquingKeysWith: max)
        guard ListeningStatsSync.anotherDeviceWrites(observed: names.seconds(observed), previous: previous.map { names.seconds($0) },
                                                     own: own) else { return }
        // The rows stay this device's under its next id: the pot under the
        // shared one is the other device's.
        guard forgetsTheId() else { return }
        Logger.library.notice("STATS another device writes under this device's id, it is left")
        _ = deviceIds.leave()
    }

    /// Whether the held start may end now: the lasting id is held, and the
    /// carrier delivered. The limit counts only over a carrier that cannot
    /// say whether it read (`StatsCarrier.saysFirstRead`); over any other a
    /// missing answer means the own pot there is unread, and a pot sent
    /// then would replace it. The limit never ends a hold for the id.
    private func firstStandMayEnd() -> Bool {
        guard let until = firstStandUntil, lastingDeviceId() != nil else { return false }
        if carrier.hasDeliveredFirst { return true }
        return !carrier.saysFirstRead && (firstStandLimitCame || ContinuousClock.now >= until)
    }

    // MARK: - The pot this device owes

    /// Whether this device's pot from before may stand unread at the far
    /// side while the rows know nothing of it, per owner. Laid down before
    /// the first rows of a fresh file land, before a write over rows that did
    /// not decode, and when an account comes that nothing rests for here:
    /// from then on the rows read as known, and the
    /// next start would publish them over the unread pot.
    nonisolated struct OwedPot: Codable, Equatable {
        var owed = false
    }
    private static let owedFamily = "statsOwed"
    private var owedOwner: String { identity() ?? Self.ledgerOwner }
    /// The mark as last read or laid, with its owner.
    private var owedHere: (owner: String, mark: OwedPot)?
    /// A title in the form the server set up here answers to now, once this
    /// device's stores moved to it; a witness sets its own.
    var titleNow: (String) -> String = {
        SubsonicProvider.canonicalItemId($0, canonical: SubsonicProvider.idsAreCanonical && !NavidromeRekeyRun.isPending())
    }
    /// Whether this run took the far side's own pot in, or found none.
    private var potMet = false
    /// The hold ended by the limit: the own pot is still unread, and is taken
    /// in when the carrier delivers after all (`takeLatePot`).
    private var endedAtLimit = false

    /// A mark that cannot be read counts as owed: the larger value per key
    /// loses nothing and counts nothing twice.
    private func owedPot() -> OwedPot {
        let owner = owedOwner
        if let owedHere, owedHere.owner == owner { return owedHere.mark }
        do {
            let mark = try shelf?.rest(OwedPot.self, of: Self.owedFamily, owner: owner) ?? OwedPot()
            owedHere = (owner, mark)
            return mark
        } catch {
            Logger.library.error("STATS owed pot mark unreadable reason=\(FailureReason.of(error), privacy: .public)")
            return OwedPot(owed: true)
        }
    }

    private func note(_ mark: OwedPot) {
        owedHere = (owedOwner, mark)
        do {
            try shelf?.lay(mark, of: Self.owedFamily, owner: owedOwner)
        } catch {
            Logger.library.error("STATS owed pot mark not laid reason=\(FailureReason.of(error), privacy: .public)")
        }
    }

    /// Whether the rows are this device's own counting alone: born in a
    /// fresh file, published nowhere, no pot taken in. Only then a pot from
    /// before and the rows add up; else the larger value per key counts. It
    /// says something of the rows, so it stands once for the device and
    /// under no account.
    nonisolated struct RowsMark: Codable, Equatable {
        var ownCountingAlone = false
    }
    private static let rowsMarkFamily = "statsRows"
    /// The mark as it lies on the shelf, once read.
    private var rowsMarkHere: RowsMark?

    /// An unreadable mark counts as none: the larger value doubles nothing.
    private var rowsAreOwnCountingAlone: Bool {
        if let rowsMarkHere { return rowsMarkHere.ownCountingAlone }
        do {
            let mark = try shelf?.rest(RowsMark.self, of: Self.rowsMarkFamily, owner: Self.ledgerOwner) ?? RowsMark()
            rowsMarkHere = mark
            return mark.ownCountingAlone
        } catch {
            Logger.library.error("STATS rows mark unreadable reason=\(FailureReason.of(error), privacy: .public)")
            return false
        }
    }

    /// Lays the mark; false when it did not land, and then what lies there
    /// still counts. Before the rows meet any pot, either way, the mark has
    /// to be gone: left standing, the next start would add a pot twice.
    private func laysRowsMark(ownCountingAlone: Bool) -> Bool {
        // An unreadable mark is laid anew: it may read again at the next start.
        _ = rowsAreOwnCountingAlone
        guard rowsMarkHere?.ownCountingAlone != ownCountingAlone else { return true }
        do {
            let mark = RowsMark(ownCountingAlone: ownCountingAlone)
            try shelf?.lay(mark, of: Self.rowsMarkFamily, owner: Self.ledgerOwner)
            rowsMarkHere = mark
            return true
        } catch {
            Logger.library.error("STATS rows mark not laid reason=\(FailureReason.of(error), privacy: .public)")
            return false
        }
    }

    /// Whether a pot from before may be unread: then nothing is published.
    /// Rows that did not decode count too: the pot still holds what they
    /// held, and once it is taken in the stock is no part any more. A table
    /// that did not read holds the publish by itself (`holdsPartOfTheRows`).
    private var owesPot: Bool {
        guard !potMet else { return false }
        return ListeningStatsSync.takesOwnPotBack(rowBase) || (tablesRead && (startMissedRows || owedPot().owed))
    }

    private var tablesRead: Bool { !unreadDays && !unreadItems }

    /// The own pot at a carrier without an account, where the rows are held
    /// by an account that came after others (the ledger parts them): it is
    /// not this account's, so the rows and what is shown take none of it. It
    /// goes out again beside the account's totals, per key the larger value,
    /// so it does not shrink; the mark stays, every start reads it first.
    private var potBeside: (owner: String, pot: ListeningStatsData)?
    private var potIsBeside: Bool {
        identity() == nil && ledger != Ledger() && !ListeningStatsSync.takesOwnPotBack(rowBase)
    }

    /// Whether the pot from before is added to what the rows hold.
    private var addsOwedPot: Bool {
        guard !publishedOrAddedPot else { return false }
        if case .fresh = rowBase { return true }
        return tablesRead && owedPot().owed && rowsAreOwnCountingAlone
    }

    /// The rows hold the pot from before, or there was none.
    private func settleOwedPot() {
        guard owedPot().owed, potBeside?.owner != owedOwner else { return }
        note(OwedPot(owed: endedAtLimit))
    }

    /// The carrier delivered after the limit had ended the hold: its own pot
    /// from before is taken in, per key the larger value, since this run
    /// published meanwhile.
    private func takeLatePot() {
        guard endedAtLimit, carrier.hasDeliveredFirst, tablesRead,
              lastingDeviceId() != nil, rereadLedgerIfUnread() else { return }
        endedAtLimit = false
        adoptOwnPot(asFreshStart: false, late: true)
        publish()
    }

    /// Set when the planned limit came; the hold ends then by itself, with
    /// no write and no change of the far side after it.
    private var firstStandLimitCame = false
    /// The number of the hold the planned limit belongs to: a limit planned
    /// for an earlier hold (another carrier, a start before) ends no later one.
    private var firstStandHoldNumber = 0

    private func firstStandLimitArrived(hold: Int) {
        guard firstStandUntil != nil, hold == firstStandHoldNumber else { return }
        firstStandLimitCame = true
        if firstStandMayEnd() { endFirstStandHold(by: "limit") }
    }

    /// How long a start holds its pot for a carrier that cannot say whether
    /// it read (the key-value store of iCloud: with nothing new there, no
    /// notice ever comes). Chosen, not measured; what such a carrier delivers
    /// after it is taken in then (`takeLatePot`).
    nonisolated static let firstStandLimit: Duration = .seconds(120)
    private let firstStandWait: Duration
    private let planLimit: LimitPlanner

    /// Until when a start without rows holds its pot for the carrier's
    /// first state; nil while nothing is held. A carrier that says when it
    /// read is waited for without a limit: the rows keep the listening.
    private var firstStandUntil: ContinuousClock.Instant?
    /// Whether the held start adds the pot to what this run counted
    /// (`addedHeldPot`): it found the rows fresh, and this process has
    /// neither published nor added a pot, so no pot holds anything of this
    /// run and the stock holds no pot yet. Written either way, though this
    /// run may have counted and written since.
    private var heldStartAddsPot = false
    /// Whether this process published, or already added a pot: from then on
    /// a pot may hold this run's seconds, or the stock holds a pot that a
    /// second one would count again, and no hold adds a pot any more.
    private var publishedOrAddedPot = false

    /// Nothing is published until the hold may end (`firstStandMayEnd`);
    /// then the own pot is taken back as at a start.
    private func holdForFirstStand() {
        firstStandUntil = ContinuousClock.now + firstStandWait
        firstStandLimitCame = false
        // The limit ends the hold by itself: before, it was asked only at
        // the next write or change, and without one the hold outlasted it.
        firstStandHoldNumber += 1
        let hold = firstStandHoldNumber
        planLimit(firstStandWait) { [weak self] in self?.firstStandLimitArrived(hold: hold) }
        heldStartAddsPot = addsOwedPot
        Logger.library.notice("STATS publish held: the carrier=\(self.carrier.name, privacy: .public) has not delivered its first state")
    }

    private func endFirstStandHold(by caller: String) {
        guard firstStandUntil != nil else { return }
        firstStandUntil = nil
        endedAtLimit = !carrier.hasDeliveredFirst
        Logger.library.notice("STATS first state by=\(caller, privacy: .public) carrier=\(self.carrier.name, privacy: .public)")
        // Asked again at the end: a pot added since the hold began is in the
        // rows, whatever the hold found at its start.
        adoptOwnPot(asFreshStart: heldStartAddsPot && !publishedOrAddedPot)
        publish()
        recompose()
    }

    /// This device's own published pot back into the stock when the rows
    /// could not be read (`ListeningStatsSync.adoptedOwnPot`): written after
    /// a fresh start; over unread rows only shown and published, and held
    /// apart, so the read that comes later can tell the pot from what this
    /// run counted (`rowsReadForWrite`). `asFreshStart` is a fresh start
    /// that held for the first state before this process published or
    /// added a pot, in this run or one before (`OwedPot`): it may have
    /// counted and written since, and the pot is added to that and written.
    /// `late`: the pot arrived after the limit.
    private func adoptOwnPot(asFreshStart: Bool, late: Bool = false) {
        // Taken back under the lasting id only: under an id for this
        // process the carrier holds nothing of this device.
        guard let lasting = lastingDeviceId() else { return }
        guard settlesTheDeviceId() else { return }
        // The published pot is the account's (`ownerPot`); the rows are the
        // device's. Without the ledger the two cannot be told apart.
        guard rereadLedgerIfUnread() else {
            Logger.library.notice("listening stats: own pot not taken back, the ledger is unread")
            return
        }
        // Read after the ledger, whose titles are matched too. Under the ids
        // and titles of now, or a pot from before the Navidrome move or with
        // outward names would count its titles beside the own.
        let ownPot = readPots()[lasting].map(inTitlesOfNow)
        guard !potIsBeside else {
            potBeside = ownPot.map { (owedOwner, $0) }
            potMet = true
            return
        }
        // One table read and the other did not: no pot is taken in over a
        // part, so both marks stay, and the pot is asked for after the read
        // (`rowsReadForWrite`).
        guard !holdsPartOfTheRows else { return }
        // Without the mark gone nothing is taken in, and the publish waits.
        guard ownPot == nil || laysRowsMark(ownCountingAlone: false) else { return }
        let base = namedLedger
        // The rows hold what was counted under the ids before as well.
        let devicePot = ownPot.map {
            ListeningStatsSync.deviceSpace(pot: ListeningStatsSync.combined($0, namedFormer.sum, ListeningStatsSync.adding),
                                           carried: base.carried, since: base.since)
        }
        // Rows that did not decode were read: the pot's value takes their
        // place once their bytes lie aside (`setUnreadAside`).
        let writes = asFreshStart || tablesRead || ListeningStatsSync.adoptionWrites(rowBase)
        // A row can hold a title under its outward name, which the pot names
        // by its id. Over unread rows the stock stays as it is: the read that
        // comes later tells the held pot from it (`potHeld`).
        let own = writes ? names.seconds(ownData) : ownData
        // A fresh start that held its publish before this process published
        // or added a pot adds the pot to what it counted since
        // (`addedHeldPot`); every other start takes the larger value per key.
        let taken = asFreshStart
            ? ListeningStatsSync.addedHeldPot(own: own, pot: devicePot)
            : ListeningStatsSync.adoptedOwnPot(takesBack: ListeningStatsSync.takesOwnPotBack(rowBase) || owesPot || late,
                                               own: own, pot: devicePot)
        potMet = true
        // The stock holds the pot now, whether the publish after goes or
        // waits (an owner not followed yet): a second sum would count it again.
        if asFreshStart, taken != nil { publishedOrAddedPot = true }
        if let adopted = taken {
            Logger.library.notice("listening stats: local rows not read (plan=\(String(describing: self.rowBase.plan), privacy: .public)), merging this device's own published pot (days=\(ownPot?.secondsPerDay.count ?? 0) items=\(ownPot?.secondsPerItem.count ?? 0)) \(writes ? "written" : "held until the rows are read", privacy: .public)")
            if writes {
                ownData = adopted
                save()
            } else {
                let added = ListeningStatsSync.above(ownData, in: adopted)
                let held = potHeld ?? ListeningStatsData()
                potHeld = ListeningStatsData(
                    secondsPerDay: held.secondsPerDay.merging(added.secondsPerDay, uniquingKeysWith: +),
                    secondsPerItem: held.secondsPerItem.merging(added.secondsPerItem, uniquingKeysWith: +))
                ownData = adopted
            }
        } else if owedPot().owed {
            // Nothing to take in: over known rows the mark goes once they
            // landed whole, an adoption before may still be on its way.
            if case .known = rowBase { save() } else { settleOwedPot() }
        }
    }

    /// Whether a write may go. Yes when every table was read, at the start
    /// or here. A table the start could not read is read again; while it
    /// still cannot be read nothing is written, because a write replaces a
    /// row's value whole and nobody knows what the unread row holds. Once
    /// it is read, each such table is rebuilt from its rows plus what this
    /// run counted above the held pot (`ListeningStatsSync.rebuilt`), and
    /// the rows are known. Only the unread tables are read again, each on
    /// its own and off the main actor, since this repeats on every held save.
    /// While any table stays unread, the day table too, which names no title:
    /// every write holds, the Navidrome move answers "not now" (`rekeyItems`)
    /// and with it the cover sweep keeps waiting (`isPending`), over every
    /// restart until the table reads. Held is said once per run in the sync
    /// history and on the statistics page as long as it lasts (`rowsHeld`).
    private func rowsReadForWrite() async -> Bool {
        guard unreadDays || unreadItems else { return true }
        let database = self.database
        let askDays = unreadDays, askItems = unreadItems
        // One read at a time: a caller that comes while one runs (the save
        // chain and the move) awaits the same read instead of a second one.
        let read: Loads
        if let running = rereading {
            read = await running.value
        } else {
            // detached because the synchronous read must not run on the main
            // actor, and it repeats on every held save while a table stays unread.
            let task = Task.detached(priority: .utility) {
                Self.readTables(database, days: askDays, items: askItems)
            }
            rereading = task
            read = await task.value
            rereading = nil
        }
        // Another caller may have finished the read while this one waited.
        // Both marks clear together, below, so either one still set means
        // no caller applied a read yet.
        guard unreadDays || unreadItems else { return true }
        let days = unreadDays ? read.days : readAtStart.days
        let items = unreadItems ? read.items : readAtStart.items
        guard let days, let items else {
            Logger.library.notice("STATS save held: rows still not read days=\(days != nil) items=\(items != nil)")
            noteHeld()
            return false
        }
        rowsHeld = false
        let publishWaited = holdsPartOfTheRows
        ownData = ListeningStatsSync.rebuilt(own: ownData, held: potHeld,
                                             readDays: unreadDays ? days.rows : nil,
                                             readItems: unreadItems ? items.rows : nil)
        // The chain takes the base of the read; a read beside the chain (the
        // move, `rekeyItems`) clears its mark too.
        rowChain.started(base: Self.startBase(days: days, items: items).base, skipped: 0)
        if stockBeforeId != nil { stockBeforeId = ListeningStatsData(secondsPerDay: days.rows, secondsPerItem: items.rows) }
        if case .unknown = rowBase { startMissedRows = true } else { startMissedRows = false }
        Logger.library.notice("STATS rows read on save: days=\(days.rows.count) items=\(items.rows.count) plan=\(String(describing: self.rowBase.plan), privacy: .public)")
        potHeld = nil
        unreadDays = false
        unreadItems = false
        readAtStart = (nil, nil)
        // The rebuilt stock left the held pot out; an owed one is asked again.
        potMet = false
        recompose()
        if publishWaited { publish() }
        return true
    }

    /// The held write, visible: the page's line while it holds, and one
    /// failed entry in the sync history per run, not one per held save.
    private func noteHeld() {
        rowsHeld = true
        guard !heldNoted else { return }
        heldNoted = true
        history.append(SyncHistory.entry(
            service: .statistics, direction: .up, counters: [], duration: 0,
            error: String(localized: "The listening statistics cannot be read, so the listening time of this session is not saved."),
            deviceId: SyncHistoryStore.entryDeviceId))
    }

    // MARK: - The owner of the totals

    /// The account signed in now (`AccessFollowers.identity`), nil when none
    /// is, and where the totals of another account rest. Only the app's
    /// store has them; every other one keeps no owner and shows the device.
    private let identity: () -> String?
    private let shelf: RestingShelf?
    /// The family's way through the shelf (`ShelfFollower`); nil without one.
    private lazy var follower: ShelfFollower? = shelf.map {
        ShelfFollower(family: Self.shelfFamily, shelf: $0, label: "STATS")
    }
    private static let shelfFamily = "stats"
    private static let ledgerFamily = "statsLedger"
    private static let ledgerOwner = "device"

    /// The base of the account that holds the device: its rest when it
    /// took the device over, and the device's totals at that moment
    /// (`ListeningStatsSync.owned`). Empty before the first change of
    /// account, so the first account owns the device's whole history.
    nonisolated struct Ledger: Codable, Equatable {
        var carried = ListeningStatsData()
        var since = ListeningStatsData()
    }
    private var ledger = Ledger()
    /// The ledger could not be read. Until it is, this device shows and
    /// publishes nothing of its own (its whole history would count as the
    /// account's), and the statistics page says so.
    @Published private(set) var ledgerUnread = false

    /// What the account that holds the device listened to here under the id
    /// of now (`FormerPots` has the rest): what is
    /// shown beside the other devices, and what is published. Nothing while
    /// the ledger is unread: no number of another account, and `publish`
    /// holds then, with or without an identity, so no empty pot goes up.
    var ownerPot: ListeningStatsData { namedFormer.own(of: accountPart(of: ownData)) }

    /// The holding account's part of `stock`, under every id it was counted.
    private func accountPart(of stock: ListeningStatsData) -> ListeningStatsData {
        Self.accountPart(device: names.seconds(stock), ledger: namedLedger, unread: ledgerUnread)
    }

    /// The ledger under the ids of this device. It and the rows can hold a
    /// title under its outward name, taken in while the episode was unknown;
    /// every sum and difference meets both sides translated.
    private var namedLedger: Ledger {
        Ledger(carried: names.seconds(ledger.carried), since: names.seconds(ledger.since))
    }

    private static func accountPart(device: ListeningStatsData, ledger: Ledger, unread: Bool) -> ListeningStatsData {
        guard !unread else { return ListeningStatsData() }
        return ListeningStatsSync.owned(device: device, carried: ledger.carried, since: ledger.since)
    }

    /// An unreadable ledger is read again, the way unread tables are;
    /// true once it is read.
    @discardableResult
    private func rereadLedgerIfUnread() -> Bool {
        guard ledgerUnread else { return true }
        guard let shelf else { return false }
        do {
            let read = try shelf.rest(Ledger.self, of: Self.ledgerFamily, owner: Self.ledgerOwner) ?? Ledger()
            let note = try shelf.note(FormerPots.self, of: Self.formerFamily, beside: Self.shelfFamily, nobody: Self.ledgerOwner)
            (formerOwner, former) = (note.owner, note.value ?? FormerPots())
            ledger = read
            ledgerUnread = false
            Logger.library.notice("STATS ledger read again")
            recompose()
            return true
        } catch {
            Logger.library.debug("STATS ledger still unreadable reason=\(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// Whether the totals belong to the account signed in now, handing them
    /// over first by the shelf's one rule (`RestingShelf.handOver`): the
    /// holder's own totals rest on the shelf, and the new account's rest
    /// becomes the base, counted from the device's totals of now. Nothing
    /// of the device's rows is removed. False while it cannot (a table or
    /// the ledger unread, the shelf not writable); nothing is published
    /// then, since it would publish the holder's totals for the account.
    private func followsTheAccount(previous: String? = nil) -> Bool {
        guard let follower, let shelf, let scope = identity() else { return true }
        rereadLedgerIfUnread()
        guard let step = follower.follow(
            to: scope, previous: previous, unread: unreadDays || unreadItems || ledgerUnread, landing: .now,
            current: { accountPart(of: ownData) },
            replace: { rest, owner, _ in
                let next = Ledger(carried: rest ?? ListeningStatsData(), since: ownData)
                // Nothing rests here for the account: its pot at the far side
                // may hold what this device heard under it before.
                if rest == nil || owedPot().owed { note(OwedPot(owed: true)) }
                guard laysRowsMark(ownCountingAlone: false) else { throw RowsHeld() }
                let arriving = try shelf.rest(FormerPots.self, of: Self.formerFamily, owner: owner)
                    ?? FormerPots(countedUnder: rest == nil ? lastingDeviceId() : nil)
                if formerOwner == Self.ledgerOwner, let left = try shelf.holding(of: Self.shelfFamily)?.from, left != owner {
                    try shelf.lay(former, of: Self.formerFamily, owner: left)
                }
                try shelf.lay(arriving, of: Self.formerFamily, owner: owner)
                try shelf.lay(next, of: Self.ledgerFamily, owner: Self.ledgerOwner)
                ledger = next
                (formerOwner, former) = (owner, arriving)
                stockBeforeId = ownData
            }) else { return false }
        switch step {
        case .kept: break
        case .first:
            potMet = false
            takesTheFormerPots(scope)
            if !owedPot().owed { note(OwedPot(owed: true)) }
        case .unread:
            Logger.library.notice("STATS owner held: rows or ledger unread")
            return false
        case .moved:
            // The ledger counts from the device's totals of now: a pot taken
            // back brings them along, and a sum would count them twice.
            potMet = false
            publishedOrAddedPot = true
            heldStartAddsPot = false
            Logger.library.notice("STATS owner moved days=\(self.ownerPot.secondsPerDay.count)")
            settlesTheDeviceId()
            recompose()
        }
        return true
    }

    // MARK: - The ids before

    private static let formerFamily = "statsFormer"
    /// What the rows hold that was counted under other ids, of the account
    /// that holds the device, and under which name it lies.
    private var former: FormerPots
    private var formerOwner: String
    private var namedFormer: FormerPots { former.mapped { names.seconds($0) } }
    /// The rows as this process, or the account, found them: what an id that
    /// arrives later does not get. Nil once the id is settled.
    private var stockBeforeId: ListeningStatsData?
    private var askedAfterABackup = false

    /// The first account takes the device's listening, the note with it. Not
    /// laid, the one from before any account still answers (`RestingShelf.note`).
    private func takesTheFormerPots(_ owner: String) {
        formerOwner = owner
        do {
            try shelf?.lay(former, of: Self.formerFamily, owner: owner)
        } catch {
            Logger.library.error("STATS former pots not laid reason=\(FailureReason.of(error), privacy: .public)")
        }
    }

    /// Whether the rows are counted under the lasting id. Another id than the
    /// noted one means that they came out of a backup of another device, or
    /// that the keychain lost the id: what they hold stays the pot of the id
    /// before, and nothing goes out until that is noted. True while no
    /// lasting id is held; nothing goes out then either.
    @discardableResult
    private func settlesTheDeviceId() -> Bool {
        guard let shelf else { return true }
        guard rereadLedgerIfUnread() else { return false }
        guard let id = lastingDeviceId() else {
            notesTheStockBeforeId()
            return true
        }
        if former.countedUnder == id, former.stockBeforeId == nil {
            stockBeforeId = nil
            return true
        }
        // Part of the rows would leave the rest to the id of now.
        guard former.countedUnder == nil || tablesRead else { return false }
        let next = former.settled(stock: accountPart(of: stockBeforeId ?? ownData), under: id)
        do {
            // The accounts that rest here were counted under this id as well.
            for owner in try shelf.owners(of: Self.shelfFamily) where owner != formerOwner {
                guard try shelf.rest(FormerPots.self, of: Self.formerFamily, owner: owner) == nil else { continue }
                try shelf.lay(FormerPots(countedUnder: former.countedUnder ?? id), of: Self.formerFamily, owner: owner)
            }
            try shelf.lay(next, of: Self.formerFamily, owner: formerOwner)
        } catch {
            Logger.library.error("STATS device id not noted reason=\(FailureReason.of(error), privacy: .public)")
            // Without a noted id the rows are this one's either way.
            return former.countedUnder == nil
        }
        if former.countedUnder != nil, former.countedUnder != id {
            Logger.library.notice("STATS another device id: the rows before stay the pot of the id before, ids=\(next.pots.count)")
        }
        former = next
        stockBeforeId = nil
        recompose()
        return true
    }

    /// While no lasting id is held, what the id before counted is laid down
    /// once: a later start reads the rows with what was heard since, and
    /// would give all of it to the id before.
    private func notesTheStockBeforeId() {
        guard former.countedUnder != nil, former.stockBeforeId == nil, tablesRead else { return }
        var next = former
        next.stockBeforeId = accountPart(of: stockBeforeId ?? ownData)
        do {
            try shelf?.lay(next, of: Self.formerFamily, owner: formerOwner)
            former = next
        } catch {
            Logger.library.error("STATS stock before the device id not laid reason=\(FailureReason.of(error), privacy: .public)")
        }
    }

    /// This device leaves its id: no account's rows are noted under it any
    /// more, so the next id takes them whole. False when that did not land.
    private func forgetsTheId() -> Bool {
        do {
            try changesFormerPots { FormerPots(countedUnder: nil, pots: $0.pots) }
            return true
        } catch {
            Logger.library.error("STATS shared device id kept: its note does not go reason=\(FailureReason.of(error), privacy: .public)")
            return false
        }
    }

    /// The same change to every account's note; the holder's last, with the
    /// one in memory.
    private func changesFormerPots(_ change: (FormerPots) -> FormerPots) throws {
        guard let shelf else { return }
        for owner in try shelf.owners(of: Self.formerFamily) where owner != formerOwner {
            guard let rest = try shelf.rest(FormerPots.self, of: Self.formerFamily, owner: owner) else { continue }
            let next = change(rest)
            if next != rest { try shelf.lay(next, of: Self.formerFamily, owner: owner) }
        }
        let next = change(former)
        if next != former { try shelf.lay(next, of: Self.formerFamily, owner: formerOwner) }
        former = next
    }

    /// Rows out of a backup may hold less than this device sent since: its
    /// own pot is read before it is written, for every account, and never
    /// added to them. A backup can carry a mark that says otherwise.
    private func asksOnceMoreAfterABackup() {
        guard let shelf, !askedAfterABackup else { return }
        do {
            if try shelf.cameFromABackup() {
                let owners = try [Self.shelfFamily, Self.formerFamily, Self.owedFamily].flatMap { try shelf.owners(of: $0) }
                for owner in Set(owners + [owedOwner, Self.ledgerOwner]) {
                    try shelf.lay(OwedPot(owed: true), of: Self.owedFamily, owner: owner)
                }
                owedHere = nil
                guard laysRowsMark(ownCountingAlone: false) else { return }
                Logger.library.notice("STATS rows out of a backup: the own pot is read before it is written")
            }
            try shelf.noteThisDevice()
            askedAfterABackup = true
        } catch {
            Logger.library.error("STATS backup not asked reason=\(FailureReason.of(error), privacy: .public)")
        }
    }

    /// A pot under the ids and titles of now.
    private func inTitlesOfNow(_ pot: ListeningStatsData) -> ListeningStatsData {
        ListeningStatsData(secondsPerDay: pot.secondsPerDay, secondsPerItem: NavidromeRekey.summed(names.seconds(pot).secondsPerItem, titleNow))
    }

    /// The pots of the ids before that nothing stands for at the carrier,
    /// whole. Over an unread far side nobody knows that.
    private func publishFormerPots() {
        guard !former.pots.isEmpty, carrier.hasDeliveredFirst else { return }
        let there = readPots()
        for (id, pot) in namedFormer.unsent(there: there) {
            carrier.publishFormer(pot, deviceId: id, by: "stats")
        }
    }

    /// A pot as this carrier takes it.
    private func limited(_ pot: ListeningStatsData) -> ListeningStatsData {
        carrier.hasRoomLimit ? ListeningStatsSync.publishable(pot, itemCap: ListeningStatsSync.itemPotCap) : pot
    }

    /// The carrier the access of this moment asks for, when it travels
    /// another way than the held one; see `PodcastCloudSync.follow`.
    func follow(_ next: @autoclosure () -> any StatsCarrier, signedIn: Bool, identityChanged: Bool = false, by caller: String) {
        let held = carrier
        guard CarrierFollow.change(&carrier, to: next, name: held.name, stop: { held.stop() },
                                   generation: &generation, signedIn: signedIn, identityChanged: identityChanged) else { return }
        // What another carrier answered says nothing about the own pot at
        // this one: where a mark stands, it is asked here.
        potMet = false
        // Back from the service: the own pot at the other carrier stood
        // still meanwhile and is read before it is written. Never as a sum,
        // the rows may hold it.
        if !signedIn, identity() == nil { note(OwedPot(owed: true)) }
        guard didStart else { return }
        startCarrier(by: caller)
    }

    /// Guard against double delivery registration: `start()` runs again when
    /// the switch is flipped on, and a second observer would double every
    /// recompose.
    private var didStart = false

    /// The episodes an outward name of a pot is matched against; a witness
    /// hands in its own.
    var episodes = KnownEpisodes.app
    /// The outward names of the pots as they were read last.
    private var names = EpisodeNames(document: [String](), known: { [] })

    /// The carrier's pots as they stand there, and the names in them. Every
    /// reader translates (`EpisodeNames.seconds`) before it compares or
    /// adds: the own pot under other names would read as another device's.
    private func readPots() -> [String: ListeningStatsData] {
        let pots = carrier.pots()
        let stated = Array(pots.values) + [ownPotSeen?.pot].compactMap { $0 }
        names = episodes.names(in: stated.flatMap { Array($0.secondsPerItem.keys) },
                               device: ([ownData, ledger.carried, ledger.since, potBeside?.pot] + Array(former.pots.values)).compactMap { $0 }.flatMap { Array($0.secondsPerItem.keys) },
                               family: Self.shelfFamily) { [weak self] in
            self?.cloudChanged()
        }
        return pots
    }

    /// Re-read the other devices and recompose the totals.
    func cloudChanged() {
        settlesTheDeviceId()
        if firstStandMayEnd() { endFirstStandHold(by: carrier.hasDeliveredFirst ? "delivered" : "limit") }
        takeLatePot()
        let pots = readPots()
        // Switched off, no other device counts, over any carrier.
        // The pot of an id before meets what is held here of it, title by title.
        foreign = stationsTravel ? Dictionary(uniqueKeysWithValues: pots.map {
            ($0.key, former.pots[$0.key] == nil ? names.seconds($0.value) : inTitlesOfNow($0.value))
        }) : [:]
        noteOwnPot(pots)
        recompose()
    }

    /// Whether one table read and the other did not: the stock is then a
    /// part of this device, and as its pot it would replace the whole one
    /// the other devices read. A start that read no row at all takes its
    /// pot back instead (`takesOwnPotBack`) and publishes that.
    private var holdsPartOfTheRows: Bool {
        !tablesRead && !ListeningStatsSync.takesOwnPotBack(rowBase)
    }

    /// This device's pot to the carrier, as it stands right now. On a
    /// carrier with a ceiling only the live items travel, capped
    /// (everything that has a position already carries its time in a
    /// channel that syncs); on a carrier with room the whole pot does.
    private func publish() {
        guard AppStorageKeys.syncAcrossDevicesEnabled else { return }
        // A start without rows writes nothing before the far side was read:
        // it may hold this device's own pot from before.
        if firstStandUntil != nil {
            guard firstStandMayEnd() else {
                Logger.library.notice("STATS publish held: the first state or the lasting device id has not arrived")
                return
            }
            endFirstStandHold(by: carrier.hasDeliveredFirst ? "delivered" : "limit")
            return
        }
        guard !holdsPartOfTheRows else {
            Logger.library.notice("STATS publish held: rows unread days=\(self.unreadDays) items=\(self.unreadItems)")
            return
        }
        guard let lasting = lastingDeviceId() else {
            Logger.library.notice("STATS publish held: no lasting device id")
            return
        }
        guard followsTheAccount() else {
            Logger.library.notice("STATS publish held: the totals wait for their owner")
            return
        }
        // Not only behind an identity: signed out of the service, the pot
        // would go up empty over the other carrier and zero this device.
        guard rereadLedgerIfUnread() else {
            Logger.library.notice("STATS publish held: the ledger is unread")
            return
        }
        // Under an id the rows were not counted under, they would count twice.
        guard settlesTheDeviceId() else {
            Logger.library.notice("STATS publish held: the device id is not settled")
            return
        }
        // A pot whose predecessor was not read is not written.
        if owesPot {
            guard carrier.hasDeliveredFirst else {
                holdForFirstStand()
                return
            }
            adoptOwnPot(asFreshStart: addsOwedPot)
            guard !owesPot else { return }
        }
        var owned = ownerPot
        if let potBeside, potBeside.owner == owedOwner {
            owned = ListeningStatsSync.adoptedOwnPot(takesBack: true, own: owned, pot: names.seconds(potBeside.pot)) ?? owned
        }
        let pot = limited(owned)
        // From here a pot may hold these rows: no later start adds one to them.
        guard laysRowsMark(ownCountingAlone: false) else {
            Logger.library.notice("STATS publish held: the mark of the rows does not go")
            return
        }
        carrier.publish(pot, deviceId: lasting, by: "stats")
        publishedOrAddedPot = true
        publishFormerPots()
    }

    /// How often the pots were merged, counted for the witness of the
    /// per-second work.
    private(set) var merges = 0

    /// Something the sum is made of changed: the sum is dropped, a surface
    /// that reads it merges again.
    private func recompose() {
        composed = nil
        objectWillChange.send()
    }

    private func compose() -> ListeningStatsData {
        let signpost = PerfSignpost.statsMerge()
        defer { signpost.end() }
        merges += 1
        return ListeningStatsSync.merged(local: ownerPot, ownDeviceId: ownDeviceId, foreign: namedFormer.shown(over: foreign))
    }

    /// The day key is STORED data, so it must not depend on the device.
    /// Without a fixed locale a non-Gregorian calendar (Buddhist, Japanese and
    /// others are selectable in iOS settings) formats the same instant as a
    /// different year: the statistics would split into two key spaces and a
    /// calendar change would orphan the history.
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func dayKey(for date: Date) -> String {
        dayFormatter.string(from: date)
    }

    /// From the player tick (1×/s while playing): add listening time to today
    /// and, when the caller knows which item is running, to that item as well.
    /// Persist to disk at most every 30 s.
    ///
    /// ONE call for both pots. A second entry point would be a second way to
    /// count, and two counters for one second is exactly how they drift apart.
    func addSeconds(_ seconds: Int, itemId: String? = nil) {
        ownData.secondsPerDay[Self.dayKey(for: Date()), default: 0] += seconds
        if let itemId, !itemId.isEmpty {
            ownData.secondsPerItem[itemId, default: 0] += seconds
        }
        recompose()
        let now = Date().timeIntervalSince1970
        if Self.saveDue(now: now, last: lastSaveAt) {
            lastSaveAt = now
            save()
        }
    }

    /// Thirty seconds since the last save, or a clock set back behind it:
    /// waiting for the clock to catch up would leave the count unsaved.
    nonisolated static func saveDue(now: TimeInterval, last: TimeInterval) -> Bool {
        now < last || now - last >= 30
    }

    /// This device's seconds per title in the form the server answers to
    /// (`NavidromeRekey.summed`); returns how many keys changed and how many
    /// there are. The days stay as they are, they name no title. A table
    /// the start could not read is read first; nil while it still cannot be
    /// read, because its rows hold titles under ids this memory lacks.
    @discardableResult
    func rekeyItems(_ map: (String) -> String) async -> (changed: Int, total: Int)? {
        guard await rowsReadForWrite() else { return nil }
        // The ledger and the totals resting for other accounts name titles
        // too; they move first, and a move that does not land holds the step.
        guard rereadLedgerIfUnread() else { return nil }
        // Read before the ledger moves, which the account's part is counted from.
        let before = ownerPot.secondsPerItem.filter { map($0.key) != $0.key }
        guard moveResting(map) else { return nil }
        // The pot kept beside the totals goes out with them.
        if let beside = potBeside {
            potBeside = (beside.owner, ListeningStatsData(secondsPerDay: beside.pot.secondsPerDay,
                                                          secondsPerItem: NavidromeRekey.summed(beside.pot.secondsPerItem, map)))
        }
        let total = ownData.secondsPerItem.count
        let changed = NavidromeRekey.changedCount(ownData.secondsPerItem.keys, map)
        guard changed > 0 else { return (0, total) }
        secondsBeforeMove.merge(before, uniquingKeysWith: max)
        ownData.secondsPerItem = NavidromeRekey.summed(ownData.secondsPerItem, map)
        // The held part moves with the keys, or the read that comes later
        // would count the pot as this run's listening under the new key.
        if let held = potHeld {
            potHeld = ListeningStatsData(secondsPerDay: held.secondsPerDay,
                                         secondsPerItem: NavidromeRekey.summed(held.secondsPerItem, map))
        }
        recompose()
        save()
        return (changed, total)
    }

    /// The ledger and every account's resting totals with their titles in
    /// the form `map` gives, laid and read back; false when one did not land.
    private func moveResting(_ map: (String) -> String) -> Bool {
        guard let shelf else { return true }
        func moved(_ data: ListeningStatsData) -> ListeningStatsData {
            ListeningStatsData(secondsPerDay: data.secondsPerDay,
                               secondsPerItem: NavidromeRekey.summed(data.secondsPerItem, map))
        }
        do {
            // The other accounts' totals first: they never meet this
            // account's numbers, and moving one twice changes nothing, so a
            // throw here leaves the ledger and the device's totals together
            // in the old space and a later run moves the rest.
            for owner in try shelf.owners(of: Self.shelfFamily) {
                guard let rest = try shelf.rest(ListeningStatsData.self, of: Self.shelfFamily, owner: owner) else { continue }
                let next = moved(rest)
                if next != rest { try shelf.lay(next, of: Self.shelfFamily, owner: owner) }
            }
            try changesFormerPots { $0.mapped(moved) }
            stockBeforeId = stockBeforeId.map(moved)
            // The ledger last, right before the device's totals: its titles
            // move with the device's, or the subtraction would meet them
            // under two names.
            let movedLedger = Ledger(carried: moved(ledger.carried), since: moved(ledger.since))
            if movedLedger != ledger {
                try shelf.lay(movedLedger, of: Self.ledgerFamily, owner: Self.ledgerOwner)
                ledger = movedLedger
            }
            return true
        } catch {
            Logger.library.error("STATS resting totals not moved reason=\(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// Seconds listened to one item, across all days.
    func seconds(forItemId itemId: String) -> Int {
        data.secondsPerItem[itemId] ?? 0
    }

    /// Items by listening time, longest first. The honest "most listened",
    /// as opposed to "most often started". `atLeast` keeps out what was
    /// barely heard, before the limit, so it takes no place.
    func topItems(limit: Int, atLeast: Int = 0,
                  matching isIncluded: (String) -> Bool = { _ in true }) -> [(id: String, seconds: Int)] {
        RankedKeys.ranked(data.secondsPerItem.filter { $0.value >= atLeast && isIncluded($0.key) })
            .prefix(limit)
            .map { (id: $0.key, seconds: $0.value) }
    }

    /// Whether the seconds per title of the other devices arrive here; the
    /// footer of the shows says so per carrier.
    var itemsTravel: Bool {
        ListeningStatsSync.itemsTravel(hasRoomLimit: carrier.hasRoomLimit, syncOn: AppStorageKeys.syncAcrossDevicesEnabled)
    }

    /// Whether the stations' seconds of the other devices are in the sums:
    /// they travel over every carrier, as long as the devices sync at all.
    var stationsTravel: Bool { AppStorageKeys.syncAcrossDevicesEnabled }

    /// Seconds per title for the titles `isIncluded` keeps. Over Mär Sync
    /// every device's titles arrive, over iCloud only the stations'.
    func itemSeconds(matching isIncluded: (String) -> Bool) -> [String: Int] {
        data.secondsPerItem.filter { isIncluded($0.key) }
    }

    /// Seconds per radio station, across all devices. The measure the
    /// "Most Played" row ranks by.
    func radioSeconds() -> [String: Int] {
        data.secondsPerItem.filter { ListeningClasses.isLive($0.key) }
    }

    /// The sync WITNESS for the diagnosis. One line per foreign
    /// device pot, so an iPad copy can answer "do the iPhone pots arrive?"
    /// without a Mac. Reads the already-fetched pots, changes nothing.
    func foreignPotOverview() -> [(device: String, daySeconds: Int, radioSeconds: Int)] {
        ListeningStatsSync.overview(pots: foreign, ownDeviceId: ownDeviceId)
    }

    /// On pause/stop: persist the remaining seconds immediately, and let the
    /// other devices see them. A published pot that lags by a whole session
    /// would make the totals wrong on the iPad in exactly the way this design
    /// is supposed to prevent.
    func flush() {
        save()
        publish()
    }

    private func save() {
        // The file takes the pot whole. The item cap belongs to publishing
        // (`ListeningStatsSync.publishable`), because a carrier's ceiling
        // can appear mid-session and a cut here would make it permanent.
        // The days are never folded any more: a day costs about five
        // bytes, and the reason for folding was the ceiling. Months already
        // folded by an earlier build stay in the pot as they are; a month
        // key is shorter than a day key and never collides with one.
        // Only the pots' entries that changed go to the rows, in order, on
        // the chain. A failure is said by the chain; the totals live on in
        // memory and the next throttled save writes again.
        rowChain.write(read: { [weak self] in
            // Over a table nobody could read nothing is written; a read
            // rebuilds the stock, and the chain takes the base it found.
            guard let self, await self.rowsReadForWrite() else { throw RowsHeld() }
            return Self.load(of: self.rowBase)
        }, take: { [weak self] in self?.ownData }, apply: { [weak self] snapshot, base, _ in
            guard let self else { return .skipped }
            // Asked before the first wait, in the turn that took the snapshot.
            // A pot the limit let out is unread too.
            let holdsPot = self.potMet, owner = self.owedOwner
            var fresh = false
            if case .fresh = base { fresh = true }
            // Over a row that did not decode too: this write may put a few
            // seconds in its place, and the next start would read them as
            // the whole.
            if fresh || self.startMissedRows, !holdsPot || self.endedAtLimit, !self.owedPot().owed {
                self.note(OwedPot(owed: true))
            }
            // Not laid, a later start takes the larger value.
            if fresh, !self.publishedOrAddedPot { _ = self.laysRowsMark(ownCountingAlone: true) }
            guard let (days, items) = await self.openRows() else { return .skipped }
            let dayBase = base.map(\.secondsPerDay)
            let itemBase = base.map(\.secondsPerItem)
            // The totals only grow or change their keys, never empty: an
            // empty table here is never what a write means.
            if dayBase.refuses(snapshot.secondsPerDay, .refused) || itemBase.refuses(snapshot.secondsPerItem, .refused) {
                Logger.library.error("STATS wipe REFUSED: empty table over days=\(dayBase.removable?.count ?? 0) items=\(itemBase.removable?.count ?? 0) plan=\(String(describing: base.plan), privacy: .public)")
                return .refused(.suspected)
            }
            // The bytes of a row that did not decode go aside before its
            // value is replaced. While they cannot, the row is neither
            // written nor removed; once they lie aside, it counts as never
            // written, whatever a save before took for landed.
            let (unread, aside) = try self.setUnreadAside()
            let dayValues = aside ? snapshot.secondsPerDay : Self.leaving(unread.days, out: snapshot.secondsPerDay)
            let itemValues = aside ? snapshot.secondsPerItem : Self.leaving(unread.items, out: snapshot.secondsPerItem)
            let d = try await days.apply(previous: Self.leaving(unread.days, out: dayBase.previous(for: snapshot.secondsPerDay)), current: dayValues)
            let i = try await items.apply(previous: Self.leaving(unread.items, out: itemBase.previous(for: snapshot.secondsPerItem)), current: itemValues)
            // Only now: a write that threw asks for them again.
            if aside { self.unreadLieAside = true }
            if base.plan != .diff || d.upserted + d.removed + i.upserted + i.removed > 0 {
                Logger.library.notice("STATS save: days=\(d.upserted)/-\(d.removed) items=\(i.upserted)/-\(i.removed) plan=\(String(describing: base.plan), privacy: .public)")
            }
            if holdsPot, self.potMet, self.owedOwner == owner { self.settleOwedPot() }
            return .landed
        })
    }

    /// The rows this build does not decode, as they lay in the tables, set
    /// aside before a write takes their place. Nobody reads them back here;
    /// they stay for a build that can.
    nonisolated struct UnreadRows: Codable, Equatable {
        var days: [String: Data] = [:]
        var items: [String: Data] = [:]
    }
    nonisolated static let unreadFamily = "statsUnread"
    /// The bytes of this start's unread rows lie aside, and a write over
    /// them landed.
    private var unreadLieAside = false

    /// The unread rows and whether they lie aside: only then may a write
    /// take their place. An earlier copy keeps its other rows; of the same
    /// row the last one stays. Throws when the rows cannot be read again:
    /// nobody knows then which ones a write must leave.
    private func setUnreadAside() throws -> (rows: UnreadRows, aside: Bool) {
        guard startMissedRows, !unreadLieAside, let reader = try database.readerNow() else { return (UnreadRows(), true) }
        let rows = UnreadRows(days: try StatsTable.undecodedNow(table: .statsDay, reader: reader),
                              items: try StatsTable.undecodedNow(table: .statsItem, reader: reader))
        do {
            guard let place = database.restingShelf else { throw RowsHeld() }
            var laid = try place.rest(UnreadRows.self, of: Self.unreadFamily, owner: Self.ledgerOwner) ?? UnreadRows()
            laid.days.merge(rows.days) { _, last in last }
            laid.items.merge(rows.items) { _, last in last }
            try place.lay(laid, of: Self.unreadFamily, owner: Self.ledgerOwner)
            Logger.library.error("STATS unread rows set aside days=\(rows.days.count) items=\(rows.items.count)")
            return (rows, true)
        } catch {
            Logger.library.error("STATS unread rows not set aside, they stay as they lie days=\(rows.days.count) items=\(rows.items.count) reason=\(FailureReason.of(error), privacy: .public)")
            return (rows, false)
        }
    }

    /// `values` without the rows that did not decode.
    private static func leaving(_ unread: [String: Data], out values: [String: Int]) -> [String: Int] {
        unread.isEmpty ? values : values.filter { unread[$0.key] == nil }
    }

    /// A table stays unread: the save holds.
    private struct RowsHeld: Error {}

    /// The read the chain takes its base from, said as rows and skipped
    /// rows, so `RowBase.afterLoad` gives back `base`. Pure.
    nonisolated static func load(of base: RowBase<ListeningStatsData>) -> (rows: ListeningStatsData?, skipped: Int) {
        switch base {
        case .known(let rows): return (rows, 0)
        case .fresh: return (nil, 0)
        case .unknown(let seen): return (seen, 1)
        }
    }

    // MARK: - Queries

    func seconds(on date: Date) -> Int {
        data.secondsPerDay[Self.dayKey(for: date)] ?? 0
    }

    func totalSeconds() -> Int {
        data.secondsPerDay.values.reduce(0, +)
    }

    func seconds(lastDays days: Int) -> Int {
        dailySeconds(lastDays: days).reduce(0) { $0 + $1.seconds }
    }

    /// The day offsets of the last `days` days, oldest first, today 0. Pure.
    /// Zero or a negative count is no day: a range with its upper bound
    /// below its lower one stops the app.
    nonisolated static func dayOffsets(lastDays days: Int) -> [Int] {
        Array((0..<max(0, days)).reversed())
    }

    /// Oldest first. Ready to render as a bar row.
    func dailySeconds(lastDays days: Int) -> [(date: Date, seconds: Int)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return Self.dayOffsets(lastDays: days).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return (day, seconds(on: day))
        }
    }

    /// Consecutive days with listening time, up to today (a listen-free today
    /// does not yet break the streak. Counting runs backwards from yesterday).
    func currentStreak() -> Int {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var streak = seconds(on: today) > 0 ? 1 : 0
        var offset = 1
        while let day = calendar.date(byAdding: .day, value: -offset, to: today),
              seconds(on: day) > 0 {
            streak += 1
            offset += 1
        }
        return streak
    }
}

extension ListeningStatsStore: AccessFollower {
    var followerName: String { "stats" }

    /// The stock follows a change of account at the moment of the change,
    /// with the sync switch off as well (`AccessFollower.followOwner`).
    func followOwner(previous: String?) {
        _ = followsTheAccount(previous: previous)
    }

    func followAccess(signedIn: Bool, identityChanged: Bool, by caller: String) {
        follow(StatsCarriers.make(), signedIn: signedIn, identityChanged: identityChanged, by: caller)
    }
}
