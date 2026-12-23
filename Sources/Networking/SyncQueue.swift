// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// Persistence abstraction of the queue. Replaceable with in-memory in tests.
protocol SyncQueueStorage {
    func load() -> [String: SyncQueue.PendingUpdate]
    func save(_ pending: [String: SyncQueue.PendingUpdate])
    /// Returns once every handed-over save has landed on disk.
    func awaitPendingWrites() async
    /// Whether the start could not read the stored entries: then the store
    /// may hold entries `load()` lacks.
    var startReadFailed: Bool { get }
    /// Whether the start missed entries, also single ones that did not
    /// decode (`RowChain.startIncomplete`).
    var startIncomplete: Bool { get }
}

extension SyncQueueStorage {
    func readAgainNow() -> Bool { !startReadFailed }

    /// A storage without rows misses nothing.
    var startIncomplete: Bool { false }
}

/// Narrow API view the flush needs. APIClient satisfies it; tests can inject a
/// mock.
@MainActor
protocol ProgressSyncAPI {
    func fetchAllProgress() async throws -> [String: BookProgress]
    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws
    /// Whether the last `fetchAllProgress` read the server's stand of
    /// `itemId` now, so a missing entry means none on the server. A source
    /// whose answer for a kind comes from an earlier listing says no while
    /// that listing did not read.
    func progressKnown(itemId: String) async -> Bool
}

extension ProgressSyncAPI {
    func progressKnown(itemId: String) async -> Bool { true }
}

/// Which server answers for ONE queued title, and under which name.
///
/// The queue used to take a single client for everything in it. That was
/// true while only the main library could queue anything; the shelf mixes
/// secondary audiobook sources now, so a `jf:` or `sub:` id lands in the
/// same queue and was then offered to the main server.
///
/// The `key` exists so the stale check asks the SAME server as the write:
/// the server state is fetched once per key, not once per queue.
struct ProgressTarget {
    let key: String
    let client: any ProgressSyncAPI
}

extension APIClient: ProgressSyncAPI {}

/// Row storage. Default outside tests. The queue is a set of items, so it
/// is one row per item in `pending_sync` (`KeyedRowStore`). The dictionary
/// in memory answers every question at once; the rows follow in the
/// keeper's serial chain as the diff against the last landed write, and
/// `awaitPendingWrites` is how the queue makes a write LAND before it
/// answers its caller (see `SyncQueue.enqueue`). What waits here are listening
/// positions that never reached the server, the one thing this app must
/// not lose quietly: a failed start read leaves the rows unknown, so the
/// first write only upserts and removes nothing it never saw.
final class SyncQueueRowStorage: SyncQueueStorage {
    private let keeper: RowKeeper<SyncQueue.PendingUpdate>
    private var pending: [String: SyncQueue.PendingUpdate] = [:]

    init(database: MaerDatabase) {
        self.keeper = RowKeeper(database: database, table: .pendingSync, label: "SYNCQUEUE")
        pending = keeper.startNow() ?? [:]
        // Rows read after a failed start join the queue; an entry this run
        // queued again is the newer one.
        keeper.adopt = { [weak self] read in
            guard let self else { return }
            self.pending = RowKeeper.union(read: read, run: self.pending)
        }
        Logger.library.notice("SYNCQUEUE start: entries=\(self.pending.count)")
    }

    func load() -> [String: SyncQueue.PendingUpdate] {
        pending
    }

    var startReadFailed: Bool { keeper.startReadFailed }
    var startIncomplete: Bool { keeper.startIncomplete }

    /// The memory is the truth at once; the rows get the diff in the chain,
    /// and a failed write keeps the entries queued in memory. Emptying is
    /// allowed: a sent entry leaves the queue, and one that stayed would be
    /// sent again.
    func save(_ pending: [String: SyncQueue.PendingUpdate]) {
        self.pending = pending
        keeper.write(emptying: .allowed) { [weak self] in self?.pending }
    }

    /// Waits for every queued write of the rows (tests, teardown).
    func awaitPendingWrites() async {
        await keeper.awaitPendingWrites()
    }
}

/// Persists unsent progress updates so they survive an app kill during an
/// offline phase. Without it a progress update would be lost if the app is
/// closed offline before the next automatic sync attempt (every 30 s).
///
/// Only the LATEST state per book is stored on purpose (a dictionary, no
/// history). Only the newest progress matters, older intermediate states would
/// be outdated anyway.
///
/// Kill-safety is the contract: `enqueue` and `remove` return only when the
/// row has landed (one atomic transaction), so an app killed after the call
/// keeps the entry. The window that remains is a kill DURING the call, the
/// same window the atomic document write had before the rows.
@MainActor
final class SyncQueue {
    static let shared = SyncQueue()

    nonisolated struct PendingUpdate: Codable, Equatable, Sendable {
        let currentTime: Double
        let duration: Double
        let isFinished: Bool
        /// ms epoch when queued. For "recently listened" in the library.
        /// Optional: entries from older app versions lack this field.
        var queuedAt: Double? = nil
        /// The server the stand was queued under, of its family
        /// (`ABSServerScope.QueueServers`): Audiobookshelf for a library id,
        /// Jellyfin or Subsonic for their titles. Optional: older entries and
        /// titles without a server of their own carry none.
        var server: String? = nil
        /// The account the stand was made under.
        var account: AccountStamp? = nil
    }

    private let storage: SyncQueueStorage

    /// Tolerance (seconds) at which a server state counts as "further ahead".
    /// The same threshold as the device reconcile in PlayerViewModel.
    private let reconcileThreshold: Double = 5

    /// For tests: inject a custom storage.
    init(storage: SyncQueueStorage, defaults: UserDefaults = AppStorageKeys.store) {
        self.storage = storage
        self.defaults = defaults
        adoptOlderHoldForm()
    }

    /// The holds of the older form (a list of servers, written by builds
    /// between the first hold and its user and mark) and entries of a
    /// foreign form become marked switches, each with a line.
    private func adoptOlderHoldForm() {
        let key = AppStorageKeys.syncQueueHeldServers
        // The one key that holds two forms, the older list or the table of
        // now: read as a cast, not through the door of lists of texts,
        // which would set the table aside.
        if let list = defaults.object(forKey: key) as? [String] {
            var moved: [String: Hold] = [:]
            for server in list { moved[ABSServerScope.identity(of: server)] = Hold(toUser: nil, switched: true) }
            defaults.removeObject(forKey: key)
            holds = moved
            Logger.library.notice("SYNCQUEUE account switch: \(list.count) holds of the older form taken as marked switches")
            return
        }
        guard let raw = defaults.dictionary(forKey: key) else {
            if defaults.object(forKey: key) != nil {
                Logger.library.error("SYNCQUEUE account switch: the holds stand in a foreign form, kept as they are")
            }
            return
        }
        for (name, value) in raw where !(value is [String: Any]) {
            Logger.library.notice("SYNCQUEUE account switch: the hold of \(name, privacy: .private(mask: .hash)) has a foreign form, taken as a marked switch")
        }
    }

    /// A witness names the stored user per server and the owner of a title.
    convenience init(storage: SyncQueueStorage, defaults: UserDefaults,
                     storedUser: ((String) -> String?)? = nil, ownerOf: ((String) -> String?)? = nil) {
        self.init(storage: storage, defaults: defaults)
        if let storedUser { self.storedUser = storedUser }
        if let ownerOf {
            self.ownerOf = ownerOf
            ownersOfAWitness = true
        }
    }

    // MARK: Another user at the same server

    /// Where the hold and the owed forgets stand: on the device, so an app
    /// ended between the new token and the forget starts with them.
    private let defaults: UserDefaults
    /// The history a pass that reached a server stands in; a witness hands
    /// its own.
    var history: () -> any SyncHistoryStoring = { SyncHistoryStore.shared }

    /// One held server: the user it was held for, and whether the switch
    /// was marked (the sign-in passed the point where the new account holds).
    struct Hold: Equatable, Sendable {
        var toUser: String?
        var switched: Bool
    }

    /// Kept as a plain dictionary, nothing to decode. An entry of a foreign
    /// form counts as a marked switch: unknown never becomes no switch, so
    /// the first flush forgets its stands rather than send them with
    /// another account's token. The older form, a list of servers, is moved
    /// to this one at the start (`adoptOlderHoldForm`), each as a marked switch.
    private var holds: [String: Hold] {
        get {
            guard let raw = defaults.dictionary(forKey: AppStorageKeys.syncQueueHeldServers) else { return [:] }
            var read: [String: Hold] = [:]
            for (name, value) in raw {
                guard let fields = value as? [String: Any] else {
                    read[name] = Hold(toUser: nil, switched: true)
                    continue
                }
                read[name] = Hold(toUser: fields["toUser"] as? String, switched: (fields["switched"] as? Bool) != false)
            }
            return read
        }
        set {
            let raw: [String: [String: Any]] = newValue.mapValues { hold in
                var fields: [String: Any] = ["switched": hold.switched]
                if let toUser = hold.toUser { fields["toUser"] = toUser }
                return fields
            }
            defaults.set(raw.isEmpty ? nil : raw, forKey: AppStorageKeys.syncQueueHeldServers)
        }
    }

    /// The holds this run set; a flush leaves them to their sign-in.
    private var heldThisRun: Set<String> = []

    /// The user name a music server stores now; nil for Audiobookshelf,
    /// whose switch is marked.
    private var storedUser: (String) -> String? = { server in
        let name = ABSServerScope.identity(of: server)
        if name == ABSServerScope.identity(of: AppStorageKeys.subsonicServerURLValue) { return AppStorageKeys.subsonicUsernameValue }
        if name == ABSServerScope.identity(of: AppStorageKeys.jellyfinServerURLValue) { return AppStorageKeys.jellyfinUsernameValue }
        return nil
    }

    /// The owner of a title without a server of its own (`ItemOwners`).
    private var ownerOf: (String) -> String? = { itemId in ItemOwnerShelf.app?.read().value?.owner(of: itemId) }

    /// Whether a witness named the owners; the judge then asks them in
    /// place of the app's register.
    private var ownersOfAWitness = false

    /// Servers held while another user signs in there: no stand of them
    /// goes out. Set before the new token, in the same step.
    var heldServers: Set<String> { Set(holds.keys) }

    /// Servers whose stands are to be forgotten once the queue reads (its
    /// start could not); none of them goes out before.
    private(set) var owedForgets: Set<String> {
        get { Set(AppStorageKeys.stringArray(AppStorageKeys.syncQueueOwedForgets, defaults: defaults) ?? []) }
        set { defaults.set(newValue.isEmpty ? nil : Array(newValue).sorted(), forKey: AppStorageKeys.syncQueueOwedForgets) }
    }

    /// Holds a server before the new user's token: written at once.
    func holdForSwitch(server: String, toUser: String?) {
        let name = ABSServerScope.identity(of: server)
        holds[name] = Hold(toUser: toUser, switched: false)
        heldThisRun.insert(name)
        Logger.library.notice("SYNCQUEUE account switch: the server is held until its stands are forgotten")
    }

    /// The switch happened: marked before the token is stored, so a start
    /// that finds the hold forgets rather than send one account's stands
    /// with another's token.
    func markSwitched(server: String) {
        let name = ABSServerScope.identity(of: server)
        guard var hold = holds[name] else { return }
        hold.switched = true
        holds[name] = hold
    }

    /// Releases a held server: after its stands were forgotten (or owed),
    /// or when the sign-in did not switch.
    func release(server: String) {
        let name = ABSServerScope.identity(of: server)
        holds[name] = nil
        heldThisRun.remove(name)
    }

    /// The one place that says whose an entry is: its stamped server, or
    /// the owner of its title for an entry from before the stamp. Hold,
    /// forget and send ask it.
    nonisolated static func entryOwner(_ itemId: String, _ update: PendingUpdate,
                                       ownerOf: (String) -> String?) -> String? {
        (update.server ?? ownerOf(itemId)).map(ABSServerScope.identity(of:))
    }

    private func owner(of itemId: String, _ update: PendingUpdate) -> String? {
        Self.entryOwner(itemId, update, ownerOf: ownerOf)
    }

    /// Whether a stand may not go out now.
    private func isHeldOrOwed(_ itemId: String, _ update: PendingUpdate) -> Bool {
        guard let name = owner(of: itemId, update) else { return false }
        return holds[name] != nil || owedForgets.contains(name) || whose(itemId, update) != .same
    }

    // MARK: A sign-in that may be another person's

    /// Whose what waits is, where a sign-in took the place of an account.
    var leftAccounts: LeftAccounts { LeftAccounts(defaults: defaults) }

    /// Whether a stand is of the person signed in now (`LeftAccounts`).
    private func whose(_ itemId: String, _ update: PendingUpdate) -> ServerAddressSwitch.Verdict {
        let left = leftAccounts
        guard !left.isEmpty, let name = owner(of: itemId, update) else { return .same }
        return left.verdict(ofStandAt: update.queuedAt, server: name)
    }

    /// Once the user is known, the stands of another person at the same
    /// server go, as at a switch, and a note nothing needs goes with them.
    private func settleLeftAccounts() async {
        guard !leftAccounts.isEmpty, storage.readAgainNow(), !storage.startReadFailed else { return }
        let pending = loadAll()
        let kept = pending.filter { whose($0.key, $0.value) != .another }
        if kept.count != pending.count {
            save(kept)
            await storage.awaitPendingWrites()
            Logger.library.notice("SYNCQUEUE the user is another one: \(pending.count - kept.count) stands of the account before removed")
        }
        var moments: [String: [Double]] = [:]
        for (itemId, update) in loadAll() {
            if let name = owner(of: itemId, update) { moments[name, default: []].append(update.queuedAt ?? 0) }
        }
        leftAccounts.prune(moments: moments)
    }

    /// A hold the start found (its sign-in ended with the app) is resolved
    /// before anything is sent: a marked switch, or a music server whose
    /// stored user is the new one, forgets (or owes) and releases; any
    /// other releases without a forget.
    private func settleStrandedHolds() async {
        for (name, hold) in holds where !heldThisRun.contains(name) {
            let switched = hold.switched || (hold.toUser != nil && storedUser(name) == hold.toUser)
            if switched { await forgetPending(onServer: name) }
            // After the wait only the hold that was found is released: a new
            // switch at the same server may have held it again meanwhile.
            guard holds[name] == hold, !heldThisRun.contains(name) else {
                Logger.library.notice("SYNCQUEUE account switch: a new hold came while a stranded one was resolved; it stays")
                continue
            }
            release(server: name)
            Logger.library.notice("SYNCQUEUE account switch: a hold from before the start resolved switched=\(switched, privacy: .public)")
        }
    }

    /// An owed forget is made once the queue reads; true when none is left.
    @discardableResult
    private func settleOwedForgets() async -> Bool {
        let owed = owedForgets
        guard !owed.isEmpty else { return true }
        guard storage.readAgainNow(), !storage.startReadFailed else { return false }
        let pending = loadAll()
        let kept = pending.filter { entry in !owed.contains(owner(of: entry.key, entry.value) ?? "") }
        if kept.count != pending.count {
            save(kept)
            await storage.awaitPendingWrites()
        }
        owedForgets = []
        Logger.library.notice("SYNCQUEUE account switch: an owed forget made after a late read, \(pending.count - kept.count) stands removed")
        return true
    }

    /// No default argument: it would be evaluated in the (nonisolated) caller
    /// context and clash with the MainActor isolation.
    private init() {
        self.storage = SyncQueueRowStorage(database: MaerDatabase.shared)
        self.defaults = AppStorageKeys.store
        adoptOlderHoldForm()
    }

    /// Returns when the entry has landed on disk. `atMs` is the moment of a
    /// stand restored from the device, which keeps its own; every other one
    /// is of now.
    func enqueue(itemId: String, currentTime: Double, duration: Double, isFinished: Bool, account: AccountStamp?, atMs: Double? = nil) async {
        var pending = loadAll()
        pending[itemId] = PendingUpdate(
            currentTime: currentTime,
            duration: duration,
            isFinished: isFinished,
            queuedAt: atMs ?? Date().timeIntervalSince1970 * 1000,
            server: ABSServerScope.server(of: itemId, in: queueServers())
        )
        save(pending)
        await storage.awaitPendingWrites()
    }

    /// Queues a stand whose write failed with `error`; says whether it
    /// waits. One of a sign-in that was replaced does not: queued now, it
    /// would carry the name of the next one and go out with its access. The
    /// device keeps the stand as before.
    func enqueue(itemId: String, currentTime: Double, duration: Double, isFinished: Bool, after error: Error,
                 atMs: Double? = nil) async -> Bool {
        guard !(error is SignInLeft) else {
            Logger.library.notice("SYNCQUEUE not queued: the stand belongs to a sign-in that was replaced item=\(itemId, privacy: .private(mask: .hash))")
            return false
        }
        await enqueue(itemId: itemId, currentTime: currentTime, duration: duration, isFinished: isFinished, account: nil, atMs: atMs)
        return true
    }

    /// The account a stand of `itemId` is of now.
    func stamp(of itemId: String) -> AccountStamp? { AccountStamp.now(of: itemId, in: defaults) }

    /// The servers a stand is queued under now: the signed-in
    /// Audiobookshelf server and the stored Jellyfin and Subsonic addresses,
    /// from the queue's own store (the app's settings for the app's queue).
    private func queueServers() -> ABSServerScope.QueueServers {
        func stored(_ key: String) -> String? {
            guard let address = defaults.string(forKey: key), !address.isEmpty else { return nil }
            return address
        }
        return ABSServerScope.QueueServers(library: defaults.string(forKey: AppStorageKeys.absSignedInServer),
                                           jellyfin: stored(AppStorageKeys.jellyfinServerURL),
                                           subsonic: stored(AppStorageKeys.subsonicServerURL))
    }

    /// How the queue judges its entries now, read once for a pass or a
    /// count: the servers of each family, the moment of the last switch of
    /// the Audiobookshelf server, and the owners of library ids, which an
    /// entry from before the stamp takes (`ItemOwners`).
    private struct Judge {
        let servers: ABSServerScope.QueueServers
        let switchedAt: Double?
        let ownerOf: (String) -> String?

        func fate(_ itemId: String, _ update: PendingUpdate) -> ABSServerScope.QueueFate {
            ABSServerScope.queueFate(itemId: itemId, entryServer: SyncQueue.entryOwner(itemId, update, ownerOf: ownerOf),
                                     queuedAt: update.queuedAt, current: servers, switchedAt: switchedAt)
        }
    }

    /// The judge from the queue's own store. The app's register of owners
    /// is read once for the pass; a witness's owners answer in its place.
    private func judge() -> Judge {
        let ownerOf: (String) -> String?
        if ownersOfAWitness {
            ownerOf = self.ownerOf
        } else {
            let owners = ItemOwnerShelf.app?.read().value
            ownerOf = { owners?.owner(of: $0) }
        }
        return Judge(servers: queueServers(),
                     switchedAt: (defaults.object(forKey: AppStorageKeys.absServerSwitchedAt) as? NSNumber)?.doubleValue,
                     ownerOf: ownerOf)
    }

    /// The stands that wait at a source: its own titles (`owns`), without
    /// the ones that wait for another server of their family or are another
    /// person's. A source's page counts these, so a mark held for a former
    /// server is no pending update there. A stand nobody can tell whose it
    /// is counts: nothing waits unseen.
    func sendableCount(where owns: (String) -> Bool) -> Int {
        let verdicts = judge()
        return loadAll().filter { owns($0.key) && verdicts.fate($0.key, $0.value) != .wait && whose($0.key, $0.value) != .another }.count
    }

    /// The stands queued under a server leave with its account when another
    /// user signs in at the same address: they were heard by the account
    /// before and must not be written into the new one. Another server is
    /// no such case (its stands wait under their own server). Returns how
    /// many went, after the write landed; nothing while the start could not
    /// read the entries.
    @discardableResult
    func forgetPending(onServer address: String) async -> Int {
        guard storage.readAgainNow(), !storage.startReadFailed else {
            // Owed: made when the queue reads, nothing of it goes out before.
            owedForgets.insert(ABSServerScope.identity(of: address))
            Logger.library.error("SYNCQUEUE account switch: the entries did not read, the forget is owed")
            return 0
        }
        let pending = loadAll()
        let name = ABSServerScope.identity(of: address)
        let kept = pending.filter { owner(of: $0.key, $0.value) != name }
        guard kept.count != pending.count else { return 0 }
        save(kept)
        await storage.awaitPendingWrites()
        Logger.library.notice("SYNCQUEUE account switch: \(pending.count - kept.count) stands of the account before removed")
        return pending.count - kept.count
    }


    /// All pending updates. For the library, so it can show the locally newest
    /// (not-yet-sent) state.
    func allPending() -> [String: PendingUpdate] {
        loadAll()
    }

    /// Whether the start missed entries (named by the move, not waited for).
    var startIncomplete: Bool { storage.startIncomplete }

    /// Every waiting update under the id in the form the server answers to
    /// (`NavidromeRekey`); where an old and a new id of one title meet, the
    /// one queued later stays. Returns how many entries changed, after the
    /// write landed. Nil while the start could not read the entries: the
    /// rows may hold old ids this memory lacks.
    @discardableResult
    func rekey(_ map: (String) -> String) async -> Int? {
        if storage.startReadFailed { return nil }
        let pending = loadAll()
        let moves = NavidromeRekey.moves(pending.keys, map)
        guard !moves.isEmpty else { return 0 }
        var rekeyed = pending
        for move in moves {
            guard let update = rekeyed.removeValue(forKey: move.from) else { continue }
            if let present = rekeyed[move.to], (present.queuedAt ?? 0) >= (update.queuedAt ?? 0) { continue }
            rekeyed[move.to] = update
        }
        save(rekeyed)
        await storage.awaitPendingWrites()
        return moves.count
    }

    /// Rewrites each queued stand's server in its one name
    /// (`ABSServerScope.identity`): an entry from before the name may carry
    /// a user and a password in its address. The Audiobookshelf server
    /// signed in now under its other scheme (http, https) is the same
    /// server: its stands take the name it has now, or they would wait for
    /// a server that never comes back; not while a forget is owed for them
    /// under the name before. Nothing while the start could
    /// not read the entries, as in `rekey`. Returns how many changed.
    @discardableResult
    func normalizeServers() async -> Int {
        if storage.startReadFailed { return 0 }
        var pending = loadAll()
        var changed = 0
        let signedIn = defaults.string(forKey: AppStorageKeys.absSignedInServer).map(ABSServerScope.identity(of:))
        // The notes first: a stand under the name before waits meanwhile.
        if let signedIn { leftAccounts.follow(signedIn) }
        for (itemId, update) in pending {
            guard let server = update.server else { continue }
            var name = ABSServerScope.identity(of: server)
            if let signedIn, ItemNamespace.serverFamily(of: itemId) == .library, holds[name] == nil, !owedForgets.contains(name),
               !ServerAddressSwitch.isSwitch(from: name, to: signedIn) {
                name = signedIn
            }
            if name != server {
                pending[itemId]?.server = name
                changed += 1
            }
        }
        guard changed > 0 else { return 0 }
        save(pending)
        await storage.awaitPendingWrites()
        return changed
    }

    /// Returns when the removal has landed on disk. Only while the stored
    /// entry is still the one the caller saw before its own write: the queue
    /// is an actor and every writer waits on the network, so a decision
    /// queued meanwhile by another path (the detail sheet, the grid) must
    /// stay. A caller that saw nothing (`nil`) removes nothing. No default:
    /// every caller says what it saw.
    func remove(itemId: String, ifStill sent: PendingUpdate?) async {
        var pending = loadAll()
        guard let stored = pending[itemId], stored == sent else { return }
        pending.removeValue(forKey: itemId)
        save(pending)
        await storage.awaitPendingWrites()
    }

    /// True if an update for this book is still queued. So the player can check
    /// after a flush whether its own state was sent.
    func hasPendingUpdate(itemId: String) -> Bool {
        loadAll()[itemId] != nil
    }

    /// The queued update itself, so the reconcile can tell a server that
    /// is behind our own queued write from a foreign device.
    func pendingUpdate(itemId: String) -> PendingUpdate? {
        loadAll()[itemId]
    }

    /// True while a flush is running. App start and reconnect could otherwise
    /// flush in parallel (duplicate/overtaking writes).
    private var flushInFlight = false

    /// Tries to send all pending updates to the server. Called at app start and
    /// on reconnect (see LibraryView). Updates that keep failing (e.g. still
    /// offline) stay in the queue and are retried on the next call.
    /// `targetFor` answers, per queued id, which server owns it. Nil means
    /// nobody does, and then nothing is sent: an entry without an owner is
    /// kept, never offered to whoever happens to be at hand.
    func flush(targetFor: (String) -> ProgressTarget?) async {
        guard !flushInFlight else { return }
        flushInFlight = true
        defer { flushInFlight = false }

        await normalizeServers()
        await settleStrandedHolds()
        await settleOwedForgets()
        await settleLeftAccounts()
        let pending = loadAll()
        guard !pending.isEmpty else { return }
        let flushStarted = Date()
        // Per owning server: what went out, and the name a music server
        // reported for itself. The history names each server it reached.
        var sentPerTarget: [String: Int] = [:]
        var musicNames: [String: String] = [:]

        // The server state per OWNING server, fetched at most once each, and
        // only for servers that actually have an entry waiting. It used to be
        // one fetch from one client for the whole queue, and for a title of a
        // secondary source that answered with nothing: the stale guard
        // („the server wins") then silently did not apply to it, because a
        // missing entry reads as "no server state", not as "wrong server".
        var serverProgressPerTarget: [String: [String: BookProgress]] = [:]
        var unreachable: Set<String> = []
        let verdicts = judge()
        let epoch = ListeningStore.ownerEpoch(in: defaults)
        for (itemId, update) in pending {
            // A stand queued under another server of its family waits for
            // it: the id carries no server, the one there now would take it
            // or answer its absence.
            let scope = verdicts.fate(itemId, update)
            if scope == .wait {
                Logger.library.notice("SYNCQUEUE waits, queued under another server item=\(itemId, privacy: .private(mask: .hash))")
                continue
            }
            guard let target = targetFor(itemId) else { continue }
            if serverProgressPerTarget[target.key] == nil, !unreachable.contains(target.key) {
                musicNames[target.key] = (target.client as? any MusicProvider)?.sourceNames[target.key]
                do {
                    serverProgressPerTarget[target.key] = try await target.client.fetchAllProgress()
                } catch {
                    // Offline, or this one server is down. Its entries stay
                    // and the next call retries THEM; the other servers are
                    // not held up by it.
                    Logger.library.notice("SYNCQUEUE fetch failed, entries stay queued: \(FailureReason.of(error), privacy: .public)")
                    unreachable.insert(target.key)
                }
            }
            guard let serverProgress = serverProgressPerTarget[target.key] else { continue }
            let apiClient = target.client
            let serverKnown = await apiClient.progressKnown(itemId: itemId)
            // Nothing below waits until the entry is dropped or sent, so
            // what is asked from here on holds for both.
            // A sign-in of another user may have held the server while this
            // flush waited for it.
            guard !isHeldOrOwed(itemId, update) else {
                Logger.library.notice("SYNCQUEUE held for an account switch item=\(itemId, privacy: .private(mask: .hash))")
                continue
            }
            // And judged again: a sign-in at another server while this
            // flush waited makes the first verdict one about the server
            // before, and the state it is compared with too. Compared all
            // the same, that state would drop the stand.
            guard judge().fate(itemId, update) == scope, targetFor(itemId)?.key == target.key else {
                Logger.library.notice("SYNCQUEUE waits, the server changed during the flush item=\(itemId, privacy: .private(mask: .hash))")
                continue
            }
            // The entry may be gone by now (an active player synced and removed
            // it successfully), or a newer state of the same title may have
            // been queued while the server was asked. Then do NOT write the
            // older state: only the entry this flush read goes out, the newer
            // one waits for the next flush.
            guard pendingUpdate(itemId: itemId) == update else { continue }
            // Server wins: if a further-ahead state is now there. E.g. because
            // another device kept listening while this one was offline. The
            // stale offline state must not overwrite it. The pending entry is
            // then dropped. A deliberate "finished" update (isFinished) is
            // exempt, since it is a status decision, not a lagging state. A
            // server entry without a known position holds the update.
            switch SyncRules.queuedFate(
                queuedTime: update.currentTime,
                queuedIsFinished: update.isFinished,
                duration: update.duration,
                server: serverProgress[itemId],
                serverKnown: serverKnown,
                queuedAtMs: update.queuedAt,
                sent: SyncRules.DeviceStand(ListeningStore.flushed(itemId, in: defaults)),
                tolerance: reconcileThreshold
            ) {
            case .drop:
                await remove(itemId: itemId, ifStill: update)
                continue
            case .hold:
                Logger.library.notice("SYNCQUEUE held, the server position is unknown item=\(itemId, privacy: .private(mask: .hash))")
                continue
            case .send:
                break
            }
            do {
                try await apiClient.updateProgress(
                    itemId: itemId,
                    currentTime: update.currentTime,
                    duration: update.duration,
                    isFinished: update.isFinished
                )
                noteSent(itemId, update, by: apiClient, epoch: epoch)
                await remove(itemId: itemId, ifStill: update)
                sentPerTarget[target.key, default: 0] += 1
            } catch {
                // A title the host says is not there gets the same answer
                // every time: the entry leaves instead of being sent on every
                // flush. Any other refusal waits (`SyncRules.queueDrops`).
                if Self.httpStatus(of: error).map(SyncRules.queueDrops(status:)) ?? false, scope != .sendKeptOnAbsence {
                    Logger.library.error("SYNCQUEUE dropped, the title is not on the server: \(FailureReason.of(error), privacy: .public)")
                    await remove(itemId: itemId, ifStill: update)
                    continue
                }
                // Still offline or another error, or an absence answer for a
                // stand queued before the signed-in server changed (the
                // answer may be the other server's). It stays queued; the
                // next attempt comes automatically.
                let switched = scope == .sendKeptOnAbsence ? " after a server switch" : ""
                Logger.library.notice("SYNCQUEUE send stays queued\(switched, privacy: .public): \(FailureReason.of(error), privacy: .public)")
            }
        }
        // Only a pass that reached a server stands in the history: a pass
        // whose every fetch failed sent nothing and asked nothing.
        guard Self.reachedServer(answered: serverProgressPerTarget.count) else {
            Logger.library.notice("SYNCQUEUE pass reached no server, not in the history")
            return
        }
        // The flush reached a server (its fetch succeeded): a write is a ring
        // entry, a clean pass only the service's stamp, so the progress sync
        // is visible in the history either way. One line per server reached,
        // under that server's name; a key behind which no server stands
        // (titles of this device, feeds) has none.
        for key in serverProgressPerTarget.keys.sorted() {
            guard let name = SyncHistory.progressSourceName(key: key, musicName: musicNames[key]) else { continue }
            let sent = sentPerTarget[key] ?? 0
            history().record(SyncHistory.entry(
                service: .absProgress, direction: .up,
                counters: [.init(key: .positionsUp, value: sent)],
                duration: Date().timeIntervalSince(flushStarted),
                source: name,
                deviceId: SyncHistoryStore.entryDeviceId, startedAt: flushStarted), moved: sent > 0)
        }
    }

    /// A stand of the queue the server took is this device's last sent
    /// stand from then on, as after a write of the player: the next start
    /// weighs it, and a reconcile knows it for its own. Only for the titles
    /// whose sent stand the player keeps (`SyncPlan.flushesBackup`), and
    /// never over a later one.
    private func noteSent(_ itemId: String, _ update: PendingUpdate, by client: any ProgressSyncAPI, epoch: Int) {
        guard let source = client as? any AudioProvider, source.capabilities.contains(.progressSync),
              !ItemNamespace.isPodcastEpisode(itemId), let atMs = update.queuedAt,
              atMs > SyncRules.DeviceStand(ListeningStore.flushed(itemId, in: defaults))?.atMs ?? 0 else { return }
        ListeningStore.noteFlushed(itemId, position: update.currentTime, atMs: atMs, epoch: epoch, in: defaults)
    }

    /// Whether a pass of the queue reached a server: at least one server
    /// answered its fetch. Only such a pass stands in the history.
    nonisolated static func reachedServer(answered: Int) -> Bool { answered > 0 }

    /// The HTTP status a progress write failed with, from any of the three
    /// server clients; nil for every other failure (offline, decoding).
    nonisolated static func httpStatus(of error: Error) -> Int? {
        if let api = error as? APIError, case .http(let code, _) = api { return code }
        if let jellyfin = error as? JellyfinClient.JellyfinError, case .http(let code) = jellyfin { return code }
        if let subsonic = error as? SubsonicClient.SubsonicError, case .http(let code) = subsonic { return code }
        return nil
    }

    private func loadAll() -> [String: PendingUpdate] {
        storage.load()
    }

    private func save(_ pending: [String: PendingUpdate]) {
        storage.save(pending)
    }
}
