// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import Synchronization

/// What a "local state" MEANS for a class of items. Not every id that can be
/// played has a position: a live stream has no end to be at, so a growing
/// number would be an invented fact that any future surface scanning the
/// stock would then read as progress.
nonisolated enum ListeningClasses {
    /// Ids whose local state is a POSITION. Everything the player can resume.
    static func keepsPosition(_ itemId: String) -> Bool {
        !isLive(itemId)
    }

    /// A live stream. Its local state is "when did I last listen", which the
    /// radio store keeps; a position would be meaningless and misleading.
    static func isLive(_ itemId: String) -> Bool {
        ItemNamespace.isRadio(itemId)
    }
}

/// THE local listening stock: every class writes here, every reading surface
/// asks here.
///
/// **The invariant:** what you listen to always stands on
/// the device too. Every class, every source, downloaded or streamed. The
/// server is a sync MEDIUM and a messenger between devices, never the sole
/// owner, and no sync may ever remove a local state without replacement.
/// One named exception, the second removal beside the user's deletion: when
/// another sync account owns the device, the part of the stock that travels
/// with the account rests on the shelf, read back, and the new account's
/// part replaces it (`replaceForNewOwner`). It removes nothing that is not
/// resting, and the way back brings it back. A third beside them: the books
/// of an account that left its Audiobookshelf server are held for it
/// (`takeAway`, `HeldStands`), and return with it (`giveBack`).
///
/// Every entry keeps the `[Double]` shape it had under the defaults keys,
/// `[position, tsMs, duration?, form?]`, so the merge rules and the carriers
/// (the podcast iCloud sync, the stand carriers) read it unchanged.
///
/// The point of the type is OWNERSHIP: the keys and the interpretation of the
/// `[Double]` shape live here. Call sites ask for values with names, so nobody
/// indexes `stored[1]` themselves again. That indexing is where the "`.last`
/// is the duration, not the timestamp" class of bugs came from.
/// An `enum` with static functions, not an instance: `UserDefaults` is not
/// `Sendable` under Swift 6, so a shared instance would need an
/// `@unchecked` escape. And the project keeps that count at zero. The store
/// to work on travels as a parameter instead, which is also what lets a test
/// use its own suite.
///
/// **Readers ask memory; the table is the store.** One defaults key per
/// position makes a read right after a write slow on a domain of tens of
/// thousands of them. So the stock of a defaults object is loaded ONCE and held in memory; a write goes to
/// memory and, through the stock's `Listener`, to the rows of the
/// database. The defaults keys are not written.
///
/// **Where the stock comes from.** The row copy installs a synchronous read
/// of its tables (`installTable`). The first start with it finds the move
/// marker absent: the old keys are then the complete stock (every build
/// before wrote them first), the rows are brought to exactly them, and the
/// marker is set once they have landed. From then on the table is the
/// stock. A second marker, set before anything of that start is written,
/// says the move began: a start that finds it without the first knows the
/// start before broke off with rows the old keys lack, and its stock is
/// both, the newer entry winning. An old key goes only once the table holds
/// its entry, the same or newer (`legacyCovered`, counted per entry); a key
/// it does not hold stays, each start counts again, and nothing but
/// `retireLegacyKeys` removes them. Without an installed table (a test
/// suite of its own) the stock is the old keys of that object and lives in
/// memory.
nonisolated enum ListeningStore {

    /// The stock of one defaults object: position entries and what this
    /// device last pushed, by item id.
    struct Stock: Sendable, Equatable {
        var backups: [String: [Double]] = [:]
        var flushed: [String: [Double]] = [:]
        /// Rows of the table that did not read (no id, no position, no
        /// moment); zero for the old keys.
        var skippedRows = 0
        /// The stand rows among them that carry their id, as they lie: no
        /// account is written in a row, so at a change of account they rest
        /// with the account they came from (`Resting.rawRows`).
        var rawRows: [RawStand] = []
        /// The rows of `stand_flushed` that did not read, by their id, as
        /// they lie (the moment in `updatedAtMs`); they rest the same way.
        var rawFlushed: [RawStand] = []
    }

    /// A stand row that does not read, as text, by its id: what the table
    /// holds, so it can go back as it lay.
    struct RawStand: Codable, Equatable, Sendable {
        var itemId: String
        var position: String?
        var updatedAtMs: String?
        var duration: String?
        var form: String?
    }

    /// Set in the defaults once the table holds the whole stock.
    static let movedKey = "positionsMovedToTable"
    /// Set in the defaults when the first start with a table begins the
    /// move, before that start writes anything.
    static let moveStartedKey = "positionsMoveStarted"

    /// The row copy's synchronous read, and whether the start it came with
    /// resumes a move that broke off before its marker.
    private struct Table: Sendable {
        let read: @Sendable () throws -> Stock?
        let resumes: Bool
    }

    private static let stocks = Mutex<[ObjectIdentifier: Stock]>([:])
    private static let tables = Mutex<[ObjectIdentifier: Table]>([:])
    /// The defaults objects whose held stock came from a failed table read:
    /// the old keys answer, and the table may hold entries they lack.
    private static let readFailures = Mutex<Set<ObjectIdentifier>>([])
    /// The defaults objects whose table read left rows unread: the stock
    /// answers without them, and the table still holds them.
    private static let rowsMissed = Mutex<Set<ObjectIdentifier>>([])
    /// How often the travelling part of a stock went to another account,
    /// per defaults object (`replaceForNewOwner`).
    private static let ownerEpochs = Mutex<[ObjectIdentifier: Int]>([:])

    /// The defaults objects a stock is held for, kept alive so an identity
    /// is never reused by another object. `UserDefaults` is not `Sendable`
    /// and cannot live in the mutex's state.
    // unsafe because it is read and written only inside `stocks.withLock`.
    nonisolated(unsafe) private static var anchors: [ObjectIdentifier: UserDefaults] = [:]

    /// Runs `body` on the held stock of `defaults`, loading it first if
    /// this is the first question about that object.
    private static func withStock<T: Sendable>(_ defaults: UserDefaults, _ body: (inout Stock) -> T) -> T {
        stocks.withLock { all in
            let id = ObjectIdentifier(defaults)
            if all[id] == nil {
                all[id] = load(defaults)
                anchors[id] = defaults
            }
            return body(&all[id]!)
        }
    }

    /// The stock at its first question: the table once the move is done,
    /// old keys and table together when a broken move resumes, the old keys
    /// before the move or without a table. The old keys are read only where
    /// they answer: after the move a readable table is the stock, and a walk
    /// over the whole domain for them would find nothing to use.
    private static func load(_ defaults: UserDefaults) -> Stock {
        guard let table = tables.withLock({ $0[ObjectIdentifier(defaults)] }) else { return loadFromDefaults(defaults) }
        let moved = defaults.bool(forKey: movedKey)
        guard moved || table.resumes else { return loadFromDefaults(defaults) }
        do {
            guard let rows = try table.read() else {
                // After the move no database is a failed read as well: the
                // old keys are empty, and nothing may be written from them.
                if moved { readFailures.withLock { _ = $0.insert(ObjectIdentifier(defaults)) } }
                Logger.library.error("STAND load: no database; the old keys answer")
                return loadFromDefaults(defaults)
            }
            if rows.skippedRows > 0 { rowsMissed.withLock { _ = $0.insert(ObjectIdentifier(defaults)) } }
            return moved ? rows : merged(loadFromDefaults(defaults), rows)
        } catch {
            readFailures.withLock { _ = $0.insert(ObjectIdentifier(defaults)) }
            Logger.library.error("STAND load failed reason=\(FailureReason.of(error), privacy: .public); the old keys answer")
            return loadFromDefaults(defaults)
        }
    }

    /// Two stocks as one, per entry the newer (a moment is the only order;
    /// on a tie the first).
    static func merged(_ first: Stock, _ second: Stock) -> Stock {
        var out = first
        for (id, entry) in second.backups {
            out.backups[id] = first.backups[id].map { newer($0, entry) } ?? entry
        }
        for (id, entry) in second.flushed where entry.count >= 2 {
            if let old = first.flushed[id], old.count >= 2, old[1] >= entry[1] { continue }
            out.flushed[id] = entry
        }
        out.rawRows = first.rawRows + second.rawRows
        out.rawFlushed = first.rawFlushed + second.rawFlushed
        return out
    }

    /// The row copy's synchronous read, for the stock of `defaults`;
    /// `resumes` when the start before broke off in the move. A stock
    /// already held is dropped, so the next question loads through it.
    static func installTable(for defaults: UserDefaults, resumes: Bool = false,
                             load: @escaping @Sendable () throws -> Stock?) {
        tables.withLock { $0[ObjectIdentifier(defaults)] = Table(read: load, resumes: resumes) }
        stocks.withLock { $0[ObjectIdentifier(defaults)] = nil }
        readFailures.withLock { _ = $0.remove(ObjectIdentifier(defaults)) }
        rowsMissed.withLock { _ = $0.remove(ObjectIdentifier(defaults)) }
    }

    /// Every stand under the id `map` gives (Navidrome's new ids), by the
    /// one move rule; returns how many moved and how many there are. Nil
    /// while the held stock came from a failed table read: the table may
    /// hold stands under old ids that the old keys lack.
    static func rekey(_ map: (String) -> String,
                      in defaults: UserDefaults = AppStorageKeys.store) -> (changed: Int, total: Int)? {
        // The first question loads the stock, so the read is decided here.
        let keys = Array(positions(in: defaults).keys)
        if readFailures.withLock({ $0.contains(ObjectIdentifier(defaults)) }) { return nil }
        let moves = NavidromeRekey.moves(keys, map)
        for move in moves { self.move(from: move.from, to: move.to, in: defaults) }
        return (moves.count, keys.count)
    }

    /// Whether the table is the stock of `defaults`.
    static func isMoved(in defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        defaults.bool(forKey: movedKey)
    }

    /// Whether a start already began the move in `defaults`.
    static func isMoveStarted(in defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        defaults.bool(forKey: moveStartedKey)
    }

    /// Records that the move begins, synchronously, before the start writes.
    static func markMoveStarted(in defaults: UserDefaults = AppStorageKeys.store) {
        defaults.set(true, forKey: moveStartedKey)
    }

    /// The old keys as they lie, for the move.
    static func legacyEntries(in defaults: UserDefaults = AppStorageKeys.store) -> Stock {
        loadFromDefaults(defaults)
    }

    /// Marks the move done for the defaults object `owner` names, once the
    /// rows hold the stock.
    static func markMoved(for owner: ObjectIdentifier) {
        stocks.withLock { _ in anchors[owner]?.set(true, forKey: movedKey) }
    }

    /// The moment (milliseconds since 1970) of the last walk over the old
    /// keys after the move. A build that writes old keys (3.2 and older)
    /// does not know it: an old key written later is that build's listening.
    static let legacyWalkKey = "positionsLegacyWalkAt"

    /// The old keys of the defaults object `owner` names, read after the
    /// move on the mirror's chain, off the start, with the moment of the
    /// walk before. Nil without that object. The walk's own moment is noted
    /// by `noteLegacyWalk` once the table was read: noted before, a read
    /// that throws would burn it, and an old key without a row written
    /// before it would never come.
    static func legacyWalk(for owner: ObjectIdentifier) -> (legacy: Stock, lastWalkMs: Double?)? {
        guard let defaults = anchored(owner) else { return nil }
        let last = defaults.double(forKey: legacyWalkKey)
        let legacy = loadFromDefaults(defaults)
        return (legacy, last > 0 ? last : nil)
    }

    /// Notes the moment of a walk over the old keys, after the table was read.
    static func noteLegacyWalk(for owner: ObjectIdentifier, atMs: Double) {
        anchored(owner)?.set(atMs, forKey: legacyWalkKey)
    }

    /// Which old position entries found after the move go into the stock:
    /// one newer than its row (a moment is the only order; on a tie the row
    /// wins and nothing is written); one without a row only when it is
    /// newer than the walk before, so a build that writes old keys wrote it
    /// since. One without a row from before that walk, or from before any
    /// noted walk, may be a state the app removed since (a cleared or
    /// forgotten title) and does not come back; its key stays, as a missing
    /// entry's key always did. Pure.
    static func lateAdoption(legacy: [String: [Double]], table: [String: [Double]],
                             lastWalkMs: Double?) -> [String: [Double]] {
        var adopt: [String: [Double]] = [:]
        for (id, entry) in legacy where entry.count >= 2 && ListeningClasses.keepsPosition(id) {
            guard let time = ProgressMark.timestamp(entry) else { continue }
            if let row = table[id] {
                if let rowTime = ProgressMark.timestamp(row), time > rowTime { adopt[id] = entry }
            } else if let lastWalkMs, time > lastWalkMs {
                adopt[id] = entry
            }
        }
        return adopt
    }

    /// Takes late old entries into the stock of `owner` like any position
    /// write (the row follows through the listener), each only while it is
    /// newer than what the stock holds then. Returns how many were written.
    @discardableResult
    static func adoptLate(_ entries: [String: [Double]], for owner: ObjectIdentifier) -> Int {
        guard let defaults = anchored(owner) else { return 0 }
        var written = 0
        for (id, entry) in entries {
            let stored = merge(id, epoch: nil, in: defaults) { current in
                guard let current else { return entry }
                guard let held = ProgressMark.timestamp(current), let time = ProgressMark.timestamp(entry) else { return nil }
                return time > held ? entry : nil
            }
            if stored != nil { written += 1 }
        }
        return written
    }

    /// Counts every old entry against the table: it is covered by the same
    /// entry or a newer one (a moment is the only order; a tombstone is an
    /// entry like any other). An old entry that is no listening state (fewer
    /// than two numbers, or a live stream) carries nothing to lose and is
    /// covered. `retire` is every covered entry, `missing` names the others.
    /// Per entry, because a missing one blocks only its own key: once the
    /// move landed, a later removal (a cleared backup, a book gone from the
    /// library) takes the row, and a key the retirement had not reached yet
    /// would otherwise block every other key for good.
    static func legacyCovered(legacy: Stock, table: Stock) -> (retire: Stock, missing: [String]) {
        var retire = legacy
        var missing: [String] = []
        func holds(_ old: [Double], _ new: [Double]?) -> Bool {
            guard let new else { return false }
            if new == old { return true }
            guard let oldTime = ProgressMark.timestamp(old), let newTime = ProgressMark.timestamp(new) else { return false }
            return newTime > oldTime
        }
        for (id, entry) in legacy.backups
        where entry.count >= 2 && ListeningClasses.keepsPosition(id) && !holds(entry, table.backups[id]) {
            retire.backups[id] = nil
            missing.append(id)
        }
        for (id, entry) in legacy.flushed where entry.count >= 2 {
            let new = table.flushed[id]
            if new != Array(entry.prefix(2)) && !((new?[1] ?? -1) > entry[1]) {
                retire.flushed[id] = nil
                missing.append("flushed \(id)")
            }
        }
        return (retire, missing.sorted())
    }

    /// Removes the old keys of `legacy` from the defaults object `owner`
    /// names: the one place the old keys are removed, and it is handed only
    /// the entries the table was found to cover.
    static func retireLegacyKeys(_ legacy: Stock, for owner: ObjectIdentifier) {
        // Used outside the lock: removing tens of thousands of keys took
        // about 0.45 ms each in the simulator, seconds in all, and the
        // readers must not wait for it.
        guard let defaults = anchored(owner) else { return }
        for id in legacy.backups.keys { defaults.removeObject(forKey: AppStorageKeys.localPosition(id)) }
        for id in legacy.flushed.keys { defaults.removeObject(forKey: AppStorageKeys.flushedPosition(id)) }
    }

    /// The defaults object `owner` names, taken under the lock for use
    /// outside it.
    private static func anchored(_ owner: ObjectIdentifier) -> UserDefaults? {
        // unsafe because the SDK says `UserDefaults` is thread-safe (its
        // header), and only the missing `Sendable` mark keeps it from
        // leaving the lock plainly.
        nonisolated(unsafe) let defaults = stocks.withLock { _ in anchors[owner] }
        return defaults
    }

    /// The one read of the position keys from the defaults: the whole old
    /// stock, every entry as it lies (the filters belong to the questions,
    /// as they did when each question read its key).
    private static func loadFromDefaults(_ defaults: UserDefaults) -> Stock {
        let backupPrefix = AppStorageKeys.localPosition("")
        let flushedPrefix = AppStorageKeys.flushedPosition("")
        var stock = Stock()
        for (key, value) in defaults.dictionaryRepresentation() {
            // The sync accepted numbers of any kind here; so does the stock,
            // or an entry the pot carried would vanish from it.
            guard let stored = (value as? [Double]) ?? (value as? [NSNumber])?.map(\.doubleValue)
            else { continue }
            if key.hasPrefix(backupPrefix) {
                stock.backups[String(key.dropFirst(backupPrefix.count))] = stored
            } else if key.hasPrefix(flushedPrefix) {
                stock.flushed[String(key.dropFirst(flushedPrefix.count))] = stored
            }
        }
        return stock
    }

    /// What the row copy of one stock hears: every write of a position (an
    /// entry, or nil for a removal), every write of what this device last
    /// pushed (`flushedPosition`), and a replacement of the stock, which it
    /// answers whether it took. A listener rather than a call into the row
    /// backend, so this file keeps to Foundation and the direction of the
    /// dependency stays Storage to Models.
    struct Listener: Sendable {
        let wrote: @Sendable (_ itemId: String, _ entry: [Double]?) -> Void
        let wroteFlushed: @Sendable (_ itemId: String, _ entry: [Double]?) -> Void
        let replaces: @Sendable (Replacement) -> Bool
    }

    /// One listener per stock, by the identity of its defaults. The app has
    /// one stock and one mirror on it; a witness that starts a mirror on a
    /// stock of its own takes no other stock's listener, so no witness
    /// depends on which other suite last started one.
    private static let listeners = Mutex<[ObjectIdentifier: Listener]>([:])

    /// Sets the listener of the stock in `defaults`; nil removes it.
    static func listen(to defaults: UserDefaults, _ listener: Listener?) {
        listeners.withLock { $0[ObjectIdentifier(defaults)] = listener }
    }

    private static func listener(of defaults: UserDefaults) -> Listener? {
        listeners.withLock { $0[ObjectIdentifier(defaults)] }
    }

    /// The one place a position write is announced from. Every path that
    /// touches the `localPosition` key of a title ends here.
    private static func announce(_ itemId: String, _ entry: [Double]?, in defaults: UserDefaults) {
        listener(of: defaults)?.wrote(itemId, entry)
    }

    private static func announceFlushed(_ itemId: String, _ entry: [Double]?, in defaults: UserDefaults) {
        listener(of: defaults)?.wroteFlushed(itemId, entry)
    }

    /// One local state, with names instead of indices.
    struct Mark: Equatable {
        let position: Double
        /// Milliseconds since 1970. An epoch, never a formatted string:
        /// zones exist in the display only.
        let updatedAtMs: Double
        /// The length this entry was written against, when it is known.
        let duration: Double?
        /// Which key answered. The crash backup or the flushed witness.
        let source: Source

        enum Source: Equatable {
            /// The per-second backup the player keeps while playing.
            case backup
            /// What this device last pushed to a server. Proof of having
            /// started even when every server-fed value says otherwise.
            case flushed
        }
    }

    // MARK: - Reading

    /// The best local witness for an id, whichever key holds it. The backup
    /// leads when both exist: it is the fresher statement by construction (the
    /// flushed one is written when the backup is retired).
    static func mark(_ itemId: String, in defaults: UserDefaults = AppStorageKeys.store) -> Mark? {
        if let stored = backup(itemId, in: defaults),
           let mark = mark(from: stored, source: .backup) {
            return mark
        }
        guard let stored = flushed(itemId, in: defaults) else { return nil }
        return mark(from: stored, source: .flushed)
    }

    static func position(_ itemId: String, in defaults: UserDefaults = AppStorageKeys.store) -> Double? {
        mark(itemId, in: defaults)?.position
    }

    /// The raw entry this device holds for a title: the backup, else the
    /// flushed one, the order `mark(_:)` reads in. For a rule that reads the
    /// array itself (`ProgressMark.reachedEnd(stored:)`).
    static func storedEntry(_ itemId: String, in defaults: UserDefaults = AppStorageKeys.store) -> [Double]? {
        backup(itemId, in: defaults) ?? flushed(itemId, in: defaults)
    }

    /// The raw entry. For the sync paths that hand the array on unchanged
    /// (iCloud blob, gpodder). Reading surfaces use `mark(_:)` instead.
    /// A stand written under another music server reads as absent
    /// (`MusicServerStampBook`); back on its server it is there again.
    static func backup(_ itemId: String, in defaults: UserDefaults = AppStorageKeys.store) -> [Double]? {
        guard !MusicServerStampBook.isElsewhere(itemId, kind: .stand, in: defaults) else { return nil }
        return withStock(defaults) { $0.backups[itemId] }
    }

    static func flushed(_ itemId: String, in defaults: UserDefaults = AppStorageKeys.store) -> [Double]? {
        guard !MusicServerStampBook.isElsewhere(itemId, kind: .stand, in: defaults) else { return nil }
        return withStock(defaults) { $0.flushed[itemId] }
    }

    static func mark(from stored: [Double], source: Mark.Source) -> Mark? {
        guard stored.count >= 2 else { return nil }
        return Mark(position: stored[0], updatedAtMs: stored[1],
                    duration: ProgressMark.markedDuration(stored), source: source)
    }

    // MARK: - Writing

    /// Record a position. `advancing` carries a known duration forward, so an
    /// entry that knows its reference point never loses it to a caller that
    /// does not. `person` is who heard it (`StandPerson`), named by the caller.
    static func record(_ itemId: String, position: Double, duration: Double,
                       atMs: Double, person: Double? = nil, epoch: Int? = nil,
                       in defaults: UserDefaults = AppStorageKeys.store) {
        guard ListeningClasses.keepsPosition(itemId) else { return }
        // A playback that began under the account before writes nothing
        // into the stock of the account now (`ownerEpoch`).
        if let epoch, epoch != ownerEpoch(in: defaults) { return }
        keepWhileUnread(defaults, .init(kind: .record, titles: [itemId])) {
            record(itemId, position: position, duration: duration, atMs: atMs, person: person, epoch: epoch, in: $0)
        }
        // A position only comes into being while listening, so this is where a
        // not-subscribed episode is written down. Listened ones only, never
        // browsed ones: otherwise the position would outlive its resolution and
        // the tile would carry no name. Idempotent, so the per-second tick
        // costs nothing.
        BrowsedEpisodes.shared.keepListened(guid: itemId, defaults: defaults)
        // Heard here: an imported position becomes this device's own.
        ForeignMarks.clearImported(itemId, in: defaults)
        // The stand of the same id on another music server is another
        // title's: nothing of it is carried forward.
        let elsewhere = MusicServerStampBook.isElsewhere(itemId, kind: .stand, in: defaults)
        let entry = withStock(defaults) { stock -> [Double]? in
            // Asked again under the stock's lock, the one the change of
            // account swaps the stock and moves the epoch under: a writer on
            // another thread cannot slip between the question and the write.
            guard holds(epoch, in: defaults) else { return nil }
            let entry = ProgressMark.advancing(elsewhere ? nil : stock.backups[itemId],
                                               position: position, duration: duration,
                                               nowMs: atMs, person: person)
            stock.backups[itemId] = entry
            return entry
        }
        guard let entry else { return }
        MusicServerStampBook.stamp(itemId, kind: .stand, in: defaults)
        announce(itemId, entry, in: defaults)
    }

    /// Whether a write that names `epoch` still writes into this stock: no
    /// epoch named, or the epoch of now. Asked inside `withStock`.
    private static func holds(_ epoch: Int?, in defaults: UserDefaults) -> Bool {
        guard let epoch else { return true }
        return epoch == ownerEpoch(in: defaults)
    }

    /// What this device pushed, and when. Written INSTEAD of removing the
    /// backup after a successful sync. A deleted witness is not a fact.
    /// `epoch` as in `record`: a round that took it before its waits writes
    /// nothing once the account changed meanwhile.
    static func noteFlushed(_ itemId: String, position: Double, atMs: Double, epoch: Int?,
                            in defaults: UserDefaults = AppStorageKeys.store) {
        keepWhileUnread(defaults, .init(kind: .flushed, titles: [itemId])) { noteFlushed(itemId, position: position, atMs: atMs, epoch: epoch, in: $0) }
        let wrote = withStock(defaults) { stock -> Bool in
            guard holds(epoch, in: defaults) else { return false }
            stock.flushed[itemId] = [position, atMs]
            return true
        }
        guard wrote else { return }
        announceFlushed(itemId, [position, atMs], in: defaults)
    }

    /// Store an entry a RULE produced. The healing paths (gpodder supplement,
    /// Apple import adoption, duration repair) decide with `ProgressMark` and
    /// hand the finished entry over. Named rather than raw, so the fence can
    /// tell "a rule wrote this" from "a call site indexed the shape itself".
    /// `epoch` as in `record`: a writer that took the epoch before its work
    /// writes nothing once the account changed meanwhile.
    static func store(_ itemId: String, entry: [Double], epoch: Int?,
                      in defaults: UserDefaults = AppStorageKeys.store) {
        guard ListeningClasses.keepsPosition(itemId), entry.count >= 2 else { return }
        keepWhileUnread(defaults, .init(kind: .other, titles: [itemId])) { store(itemId, entry: entry, epoch: epoch, in: $0) }
        let wrote = withStock(defaults) { stock -> Bool in
            guard holds(epoch, in: defaults) else { return false }
            stock.backups[itemId] = entry
            return true
        }
        guard wrote else { return }
        MusicServerStampBook.stamp(itemId, kind: .stand, in: defaults)
        stored(itemId, entry, in: defaults)
    }

    /// Store the mark a person set in a list, heard or not heard. The one
    /// door of every such mark: it also ends the hold of another device's
    /// further place (`RunningPlay`), which would go over it otherwise.
    static func storeMark(_ itemId: String, entry: [Double], epoch: Int?,
                          in defaults: UserDefaults = AppStorageKeys.store) {
        if let atMs = ProgressMark.timestamp(entry) {
            RunningPlay.marked(itemId, atMs: atMs, epoch: epoch ?? ownerEpoch(in: defaults))
        }
        store(itemId, entry: entry, epoch: epoch, in: defaults)
    }

    /// One read and one write of an entry under the stock's lock: `rule`
    /// gets the entry as it stands and returns the one to store, or nil for
    /// none. A writer off the main thread that decides from the entry
    /// (gpodder's merge) loses no write that came between its read and its
    /// write. Returns what it stored; nil also when `epoch` is no longer the
    /// account's.
    @discardableResult
    static func merge(_ itemId: String, epoch: Int?, in defaults: UserDefaults = AppStorageKeys.store,
                      _ rule: ([Double]?) -> [Double]?) -> [Double]? {
        guard ListeningClasses.keepsPosition(itemId) else { return nil }
        // A rule decides from the entry as it stands; on a stock from a
        // failed read that entry is not known, so nothing is decided or
        // written, and the caller asks again at its next round.
        _ = withStock(defaults) { _ in 0 }
        if readStandsFailed(defaults), !readAgainAfterFailure(in: defaults) {
            Logger.library.notice("STAND merge set out: the table did not read")
            return nil
        }
        let entry = withStock(defaults) { stock -> [Double]? in
            guard holds(epoch, in: defaults),
                  let entry = rule(stock.backups[itemId]), entry.count >= 2 else { return nil }
            stock.backups[itemId] = entry
            return entry
        }
        guard let entry else { return nil }
        stored(itemId, entry, in: defaults)
        return entry
    }

    /// What follows a stored entry. Third write path for a position, so it
    /// carries the same rule as the two above: a position must not outlive
    /// its resolution. Marking an episode as played by hand writes the end
    /// position through here, and without this the tile would carry no name.
    /// A zero entry is the unplayed tombstone and states the opposite, so it
    /// writes nothing down.
    private static func stored(_ itemId: String, _ entry: [Double], in defaults: UserDefaults) {
        if entry[0] > 0 {
            BrowsedEpisodes.shared.keepListened(guid: itemId, defaults: defaults)
        } else {
            // The tombstone forgets what another app knew about the episode.
            ForeignMarks.clear(itemId, in: defaults)
        }
        announce(itemId, entry, in: defaults)
    }

    /// Record WHAT an item was started as. Called once at playback start, from
    /// the source that knows. Never derived later, because the fact that
    /// answers it (the item's collections) is only warm while the item is
    /// loaded.
    ///
    /// Writes onto the existing entry when there is one, and creates a minimal
    /// one otherwise: the row that reads this needs an entry to hang a time on,
    /// and the position tick would create it a second later anyway. Position 0
    /// reads as "unplayed" everywhere, so nothing is invented.
    static func noteStartedForm(_ itemId: String, form: ProgressMark.StartedForm,
                                atMs: Double, in defaults: UserDefaults = AppStorageKeys.store) {
        guard ListeningClasses.keepsPosition(itemId) else { return }
        // Playback start is the earliest moment at which "this was listened to"
        // is true. Same rule as in `record`.
        BrowsedEpisodes.shared.keepListened(guid: itemId, defaults: defaults)
        keepWhileUnread(defaults, .init(kind: .other, titles: [itemId])) { noteStartedForm(itemId, form: form, atMs: atMs, in: $0) }
        let entry = withStock(defaults) { stock in
            let existing = stock.backups[itemId]
            let entry = ProgressMark.entry(position: existing?.first ?? 0,
                                           duration: existing.flatMap(ProgressMark.markedDuration) ?? 0,
                                           nowMs: existing.flatMap(ProgressMark.timestamp) ?? atMs,
                                           form: form, person: existing.flatMap(StandPerson.number(in:)))
            stock.backups[itemId] = entry
            return entry
        }
        // Built on the entry as it stands: on a stock from a failed read
        // that entry is not known, and a position 0 of now would win over
        // the table's real row. It waits for the read (`keepWhileUnread`).
        guard !readStandsFailed(defaults) else { return }
        announce(itemId, entry, in: defaults)
    }

    /// What an entry says it was started as. Nil when it predates this.
    static func startedForm(_ itemId: String,
                            in defaults: UserDefaults = AppStorageKeys.store) -> ProgressMark.StartedForm? {
        backup(itemId, in: defaults).flatMap(ProgressMark.markedForm)
    }

    /// Does this id hold a local state at all? The existence question, asked
    /// without reading a shape.
    static func hasStand(_ itemId: String, in defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        backup(itemId, in: defaults) != nil
    }

    /// `epoch` as in `record`: the backup of the account now is not the one
    /// a round of the account before may clear.
    static func clearBackup(_ itemId: String, epoch: Int?, in defaults: UserDefaults = AppStorageKeys.store) {
        keepWhileUnread(defaults, .init(kind: .other, titles: [itemId])) { clearBackup(itemId, epoch: epoch, in: $0) }
        let cleared = withStock(defaults) { stock -> Bool in
            guard holds(epoch, in: defaults) else { return false }
            stock.backups[itemId] = nil
            return true
        }
        guard cleared else { return }
        announce(itemId, nil, in: defaults)
    }

    // MARK: - Moving and forgetting

    /// Re-keying (an rss episode adopted by the server): the state MOVES, it
    /// is not copied over whatever the target already holds. The target wins
    /// when it is newer. Otherwise a device that already listened to the
    /// server-side twin would lose that by being re-keyed.
    static func move(from old: String, to new: String,
                     in defaults: UserDefaults = AppStorageKeys.store) {
        // A move onto itself changes nothing and says nothing: the body below
        // would write the stand and then clear the same key.
        guard old != new else { return }
        keepWhileUnread(defaults, .init(kind: .other, titles: [old, new])) { move(from: old, to: new, in: $0) }
        let winner: [Double]? = withStock(defaults) { stock in
            guard let arriving = stock.backups[old] else { return nil }
            let winner = newer(arriving, stock.backups[new])
            stock.backups[new] = winner
            stock.backups[old] = nil
            return winner
        }
        guard let winner else { return }
        // Decided between two entries the stock may not know after a failed
        // read: it waits for the read (`keepWhileUnread`).
        guard !readStandsFailed(defaults) else { return }
        announce(new, winner, in: defaults)
        announce(old, nil, in: defaults)
    }

    /// Newest timestamp wins; a missing side loses. Pure so the rule is
    /// testable without a store.
    static func newer(_ a: [Double], _ b: [Double]?) -> [Double] {
        guard let b, let bTime = ProgressMark.timestamp(b) else { return a }
        guard let aTime = ProgressMark.timestamp(a) else { return b }
        return aTime >= bTime ? a : b
    }

    /// The ONE legitimate removal: the user deleted the item itself, so its
    /// state has nothing left to belong to. Every other path replaces instead
    /// of removing. That is the invariant.
    static func forgetUserDeleted(_ itemId: String, in defaults: UserDefaults = AppStorageKeys.store) {
        keepWhileUnread(defaults, .init(kind: .other, titles: [itemId])) { forgetUserDeleted(itemId, in: $0) }
        withStock(defaults) { stock in
            stock.backups[itemId] = nil
            stock.flushed[itemId] = nil
        }
        announce(itemId, nil, in: defaults)
        announceFlushed(itemId, nil, in: defaults)
        ForeignMarks.clear(itemId, in: defaults)
    }

    /// Removes the backups whose ids `shouldForget` names, as the cleanup of
    /// titles that no longer exist asks. Each removal is announced like any
    /// other, so the row copy follows.
    static func forgetBackups(where shouldForget: (String) -> Bool,
                              in defaults: UserDefaults = AppStorageKeys.store) {
        for id in withStock(defaults, { $0.backups.keys.filter(shouldForget) }) {
            keepWhileUnread(defaults, .init(kind: .other, titles: [id])) { clearBackup(id, epoch: nil, in: $0) }
        }
        let gone: [String] = withStock(defaults) { stock in
            let ids = stock.backups.keys.filter(shouldForget)
            for id in ids {
                stock.backups[id] = nil
            }
            return ids
        }
        for id in gone { announce(id, nil, in: defaults) }
    }

    /// The titles of `held` leave the stock, after the caller laid them where
    /// they wait for their account. The epoch stays: what plays from other
    /// sources goes on writing.
    static func takeAway(_ held: Resting, in defaults: UserDefaults = AppStorageKeys.store) {
        let titles = Array(Set(held.backups.keys).union(held.flushed.keys))
        guard !titles.isEmpty else { return }
        keepWhileUnread(defaults, .init(kind: .other, titles: titles)) { takeAway(held, in: $0) }
        withStock(defaults) { stock in
            for id in held.backups.keys { stock.backups[id] = nil }
            for id in held.flushed.keys { stock.flushed[id] = nil }
        }
        for id in held.backups.keys { announce(id, nil, in: defaults) }
        for id in held.flushed.keys { announceFlushed(id, nil, in: defaults) }
    }

    /// The way back: per title the newer of the two entries stays.
    static func giveBack(_ held: Resting, in defaults: UserDefaults = AppStorageKeys.store) {
        let titles = Array(Set(held.backups.keys).union(held.flushed.keys))
        guard !titles.isEmpty else { return }
        keepWhileUnread(defaults, .init(kind: .other, titles: titles)) { giveBack(held, in: $0) }
        let back = withStock(defaults) { stock -> Resting in
            let back = Resting(backups: held.backups.filter { newer($0.value, stock.backups[$0.key]) != stock.backups[$0.key] },
                               flushed: held.flushed.filter { newer($0.value, stock.flushed[$0.key]) != stock.flushed[$0.key] })
            stock.backups.merge(back.backups) { $1 }
            stock.flushed.merge(back.flushed) { $1 }
            return back
        }
        for (id, entry) in back.backups { announce(id, entry, in: defaults) }
        for (id, entry) in back.flushed { announceFlushed(id, entry, in: defaults) }
    }

    // MARK: - The owner of the stock

    /// The travelling part of a stock as it rests for an account.
    struct Resting: Codable, Equatable, Sendable {
        var backups: [String: [Double]] = [:]
        var flushed: [String: [Double]] = [:]
        /// Stand rows that did not read, resting with this account. A rest
        /// of the older form has none; a raw part this build cannot read is
        /// skipped, never the whole rest.
        var rawRows: [RawStand] = []
        /// Rows of `stand_flushed` that did not read, resting with this account.
        var rawFlushed: [RawStand] = []
        /// The plays of the account that still wait for a further place, or
        /// hold one (`RunningPlayRow`).
        var plays: [String: RunningPlayRow.Stored] = [:]

        private enum CodingKeys: String, CodingKey {
            case backups, flushed, rawRows, rawFlushed, plays
        }

        init(backups: [String: [Double]] = [:], flushed: [String: [Double]] = [:], rawRows: [RawStand] = [],
             rawFlushed: [RawStand] = [], plays: [String: RunningPlayRow.Stored] = [:]) {
            self.backups = backups
            self.flushed = flushed
            self.rawRows = rawRows
            self.rawFlushed = rawFlushed
            self.plays = plays
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            backups = try container.decodeIfPresent([String: [Double]].self, forKey: .backups) ?? [:]
            flushed = try container.decodeIfPresent([String: [Double]].self, forKey: .flushed) ?? [:]
            rawRows = Self.part(container, .rawRows) ?? []
            rawFlushed = Self.part(container, .rawFlushed) ?? []
            plays = Self.part(container, .plays) ?? [:]
        }

        private static func part<Part: Decodable>(_ container: KeyedDecodingContainer<CodingKeys>, _ part: CodingKeys) -> Part? {
            do {
                return try container.decodeIfPresent(Part.self, forKey: part)
            } catch {
                Logger.library.error("STAND rest: \(part.stringValue, privacy: .public) not read and skipped: \(FailureReason.of(error), privacy: .public)")
                return nil
            }
        }

        /// This rest with what its account wrote into `stock` since
        /// `begunAtMs`, the moment its replacement began: until that lands
        /// the rows hold the stands of both accounts. An entry is this
        /// account's when it is no older than that moment and newer than
        /// what rests for the account that `left` (another device's clock
        /// may run ahead). Per title the newer of the two stays.
        func keeping(writtenSince begunAtMs: Double, in stock: Resting, left: Resting?) -> Resting {
            func joined(_ own: [String: [Double]], _ live: [String: [Double]], _ left: [String: [Double]]) -> [String: [Double]] {
                let written = live.filter { id, entry in
                    guard let at = ProgressMark.timestamp(entry), at >= begunAtMs else { return false }
                    return at > (ProgressMark.timestamp(left[id]) ?? -1)
                }
                return own.merging(written) { ListeningStore.newer($0, $1) }
            }
            var kept = self
            kept.backups = joined(backups, stock.backups, left?.backups ?? [:])
            kept.flushed = joined(flushed, stock.flushed, left?.flushed ?? [:])
            return kept
        }
    }

    /// Counts the hand-overs of the stock to another account. A playback
    /// takes it when it starts and hands it to every write, send and claim
    /// (`record(epoch:)`): a playback that began under the account before
    /// then writes nothing into the stock of the account now.
    static func ownerEpoch(in defaults: UserDefaults = AppStorageKeys.store) -> Int {
        ownerEpochs.withLock { $0[ObjectIdentifier(defaults)] ?? 0 }
    }

    /// Whether the table read at the start left rows unread (a failed read
    /// as a whole, or rows that did not read): a pass that must reach every
    /// stand names it (the id move), and nothing holds on it.
    static func startMissedRows(in defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        _ = withStock(defaults) { _ in 0 }
        let id = ObjectIdentifier(defaults)
        return readFailures.withLock { $0.contains(id) } || rowsMissed.withLock { $0.contains(id) }
    }

    /// Reads the table again after a failed read. On success the stock is
    /// the table's, and every write kept meanwhile is done again on it, in
    /// its order, so each builds on the title's real entry and only then
    /// reaches the table. False while the read still fails or there is no
    /// table.
    @discardableResult
    static func readAgainAfterFailure(in defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        let id = ObjectIdentifier(defaults)
        guard readFailures.withLock({ $0.contains(id) }),
              let table = tables.withLock({ $0[id] }) else { return false }
        let rows: Stock
        do {
            guard let read = try table.read() else { return false }
            rows = read
        } catch {
            return false
        }
        let moved = defaults.bool(forKey: movedKey)
        let stock = moved ? rows : merged(loadFromDefaults(defaults), rows)
        stocks.withLock { $0[id] = stock }
        if rows.skippedRows > 0 { rowsMissed.withLock { _ = $0.insert(id) } }
        readFailures.withLock { _ = $0.remove(id) }
        let kept = heldWrites.withLock { $0.removeValue(forKey: id) ?? [] }
        for held in kept { held.write(defaults) }
        Logger.library.notice("STAND read again after a failed read, replayed=\(kept.count)")
        return true
    }

    /// Runs `work` on the stock the table gives once it reads, in the order
    /// of the writes kept meanwhile. Nothing while the table reads.
    static func onceRead(in defaults: UserDefaults, _ work: @escaping @Sendable (UserDefaults) -> Void) {
        keepWhileUnread(defaults, .init(kind: .other, titles: []), work)
    }

    /// How many writes wait for a read of the table that succeeds.
    static func heldWriteCount(in defaults: UserDefaults = AppStorageKeys.store) -> Int {
        heldWrites.withLock { $0[ObjectIdentifier(defaults)]?.count ?? 0 }
    }

    /// Writes made while the stock stands on a failed read, per stock, in
    /// their order: done again on the stock the table gives once it reads.
    /// A kept write holds no defaults; the read that succeeds hands in its
    /// own, so nothing unchecked carries them.
    private static let heldWrites = Mutex<[ObjectIdentifier: [HeldWrite]]>([:])

    /// A kept write with what `HeldWrites` asks of it: its kind and titles.
    private struct HeldWrite: Sendable {
        var mark: HeldWrites.Mark
        var write: @Sendable (UserDefaults) -> Void
    }

    /// Before a write: while the stock stands on a failed read, the table is
    /// read again; if it still fails, the write is kept to be done again and
    /// true says so. The caller then applies it to the stock of this run and
    /// announces it; the mirror, which stands on the same failed read, writes
    /// to the table only what is newer than its row and removes nothing
    /// (`StandMirror.note`, witness `aFailedReadWritesOnlyNewer`). A tick or a
    /// flush replaces the one of its title kept before it (`HeldWrites`), so
    /// a lasting failure keeps a bounded number per title; the line comes
    /// only when the count grew.
    @discardableResult
    private static func keepWhileUnread(_ defaults: UserDefaults, _ mark: HeldWrites.Mark,
                                        _ again: @escaping @Sendable (UserDefaults) -> Void) -> Bool {
        _ = withStock(defaults) { _ in 0 }
        let id = ObjectIdentifier(defaults)
        guard readFailures.withLock({ $0.contains(id) }) else { return false }
        if readAgainAfterFailure(in: defaults) { return false }
        let (count, grew) = heldWrites.withLock { held -> (Int, Bool) in
            var list = held[id, default: []]
            let replaced = HeldWrites.replaced(by: mark, in: list.map(\.mark))
            if let replaced { list.remove(at: replaced) }
            list.append(HeldWrite(mark: mark, write: again))
            held[id] = list
            return (list.count, replaced == nil)
        }
        if grew { Logger.library.notice("STAND write kept after a failed read, kept=\(count)") }
        return true
    }

    private static func readStandsFailed(_ defaults: UserDefaults) -> Bool {
        readFailures.withLock { $0.contains(ObjectIdentifier(defaults)) }
    }

    /// Whether the stock answered from the old keys after a failed table
    /// read: then it is not whole, and nothing of it may rest or go.
    static func readFailed(in defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        _ = withStock(defaults) { _ in 0 }
        return readFailures.withLock { $0.contains(ObjectIdentifier(defaults)) }
    }

    /// The part `resting(where:in:)` gives, for the stock of the defaults
    /// `owner` names, as far as it is loaded; nil before it is (the rows'
    /// side, which holds no defaults).
    static func resting(where travels: (String) -> Bool, of owner: ObjectIdentifier) -> Resting? {
        stocks.withLock { all in
            all[owner].map { stock in
                Resting(backups: stock.backups.filter { travels($0.key) },
                        flushed: stock.flushed.filter { travels($0.key) },
                        rawRows: stock.rawRows.filter { travels($0.itemId) },
                        rawFlushed: stock.rawFlushed.filter { travels($0.itemId) })
            }
        }
    }

    /// The part of the stock `travels` names, for the shelf.
    static func resting(where travels: (String) -> Bool, in defaults: UserDefaults = AppStorageKeys.store) -> Resting {
        var part = withStock(defaults) { stock in
            Resting(backups: stock.backups.filter { travels($0.key) },
                    flushed: stock.flushed.filter { travels($0.key) },
                    rawRows: stock.rawRows.filter { travels($0.itemId) },
                    rawFlushed: stock.rawFlushed.filter { travels($0.itemId) })
        }
        part.plays = RunningPlayRow.resting(where: travels, in: defaults)
        return part
    }

    /// A replacement of the stock that must land as one with its mark
    /// (`OwnerMark`): the rows take the travelling part as it stands when
    /// their write runs, and `landed` hears that it landed with the mark.
    struct Replacement: Sendable {
        let family: String
        let name: String
        let travels: @Sendable (String) -> Bool
        let landed: @Sendable () -> Void
    }

    /// THE SECOND legitimate removal (see the invariant above): another
    /// account owns the device. The part `travels` names leaves, after its
    /// rest was laid and read back by the caller, and the new account's
    /// rest takes its place (nil: none, its carrier fills it). The rows
    /// follow, as one write with the replacement's mark where one is given
    /// and the rows take it, else change by change; no side effect of
    /// `store` runs, nothing here was heard. The epoch moves on.
    static func replaceForNewOwner(with incoming: Resting?, where travels: (String) -> Bool,
                                   in defaults: UserDefaults = AppStorageKeys.store, replacement: Replacement? = nil) {
        let changes = withStock(defaults) { stock -> (backups: [(String, [Double]?)], flushed: [(String, [Double]?)]) in
            var backups: [(String, [Double]?)] = []
            var flushed: [(String, [Double]?)] = []
            for id in stock.backups.keys where travels(id) && incoming?.backups[id] == nil {
                stock.backups[id] = nil
                backups.append((id, nil))
            }
            for (id, entry) in incoming?.backups ?? [:] where stock.backups[id] != entry {
                stock.backups[id] = entry
                backups.append((id, entry))
            }
            for id in stock.flushed.keys where travels(id) && incoming?.flushed[id] == nil {
                stock.flushed[id] = nil
                flushed.append((id, nil))
            }
            for (id, entry) in incoming?.flushed ?? [:] where stock.flushed[id] != entry {
                stock.flushed[id] = entry
                flushed.append((id, entry))
            }
            // The raw rows go with the account they came from, and those of
            // the account that comes return, never over an entry it holds.
            stock.rawRows = stock.rawRows.filter { !travels($0.itemId) }
                + (incoming?.rawRows ?? []).filter { travels($0.itemId) && stock.backups[$0.itemId] == nil }
            stock.rawFlushed = stock.rawFlushed.filter { !travels($0.itemId) }
                + (incoming?.rawFlushed ?? []).filter { travels($0.itemId) && stock.flushed[$0.itemId] == nil }
            // The epoch moves in the same lock as the swap: a write that asks
            // for the epoch under this lock sees either both or neither.
            ownerEpochs.withLock { $0[ObjectIdentifier(defaults), default: 0] += 1 }
            return (backups, flushed)
        }
        // The plays go and come with the stands they began at.
        RunningPlayRow.replace(with: incoming?.plays ?? [:], where: travels, in: defaults)
        RunningPlay.comesBack(in: defaults)
        // With rows that take a replacement whole, it goes as one write with
        // its mark; else every change is announced as before.
        if let replacement {
            // Where a replacement goes instead of one write per entry: the
            // listener of this stock, the rows (`StandMirror`).
            if listener(of: defaults)?.replaces(replacement) == true {
                return
            }
            // No rows take the stock here: the replacement has landed.
            replacement.landed()
        }
        for (id, entry) in changes.backups { announce(id, entry, in: defaults) }
        for (id, entry) in changes.flushed { announceFlushed(id, entry, in: defaults) }
    }

    // MARK: - Scanning

    /// Every id the stock holds a backup for, with its entry, for the
    /// scanners over all stands. The class filter belongs here, so no surface
    /// has to remember that a live stream writes nothing worth reading.
    static func positions(in defaults: UserDefaults = AppStorageKeys.store) -> [String: [Double]] {
        let held = withStock(defaults) { stock in
            stock.backups.filter { $0.value.count >= 2 && ListeningClasses.keepsPosition($0.key) }
        }
        return held.filter { !MusicServerStampBook.isElsewhere($0.key, kind: .stand, in: defaults) }
    }

    /// The position entries of a passed dictionary in the defaults' shape,
    /// by item id: for the pure rules whose witnesses hand one in. Reads no
    /// defaults.
    static func positions(inDictionary dictionary: [String: Any]) -> [String: [Double]] {
        let prefix = AppStorageKeys.localPosition("")
        var out: [String: [Double]] = [:]
        for (key, value) in dictionary where key.hasPrefix(prefix) {
            if let stored = value as? [Double] { out[String(key.dropFirst(prefix.count))] = stored }
        }
        return out
    }

    /// Every pushed witness, for the row copy.
    static func allFlushed(in defaults: UserDefaults = AppStorageKeys.store) -> [String: [Double]] {
        withStock(defaults) { $0.flushed }.filter { !MusicServerStampBook.isElsewhere($0.key, kind: .stand, in: defaults) }
    }
}
