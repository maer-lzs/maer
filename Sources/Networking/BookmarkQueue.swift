// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// Offline support for bookmarks: create/delete that does not reach the server
/// is persisted here and retried later (like `SyncQueue`). Additionally, the
/// list last loaded from the server is cached per book so the bookmark sheet
/// can show something offline too.
///
/// Ops keep their ORDER (array, not dictionary): a delete after a create of the
/// same position must reach the server in that order.
@MainActor
final class BookmarkQueue {
    static let shared = BookmarkQueue()

    nonisolated enum Operation: Codable, Equatable, Sendable {
        case create(itemId: String, time: Double, title: String, server: String? = nil)
        case delete(itemId: String, time: Double, server: String? = nil)

        var itemId: String {
            switch self {
            case .create(let id, _, _, _), .delete(let id, _, _): return id
            }
        }

        /// The server the operation was made under; nil for one stored
        /// before operations named it.
        var server: String? {
            switch self {
            case .create(_, _, _, let server), .delete(_, _, let server): return server
            }
        }

        /// The same operation, named for `server`.
        func under(_ server: String?) -> Operation {
            switch self {
            case .create(let id, let time, let title, _): return .create(itemId: id, time: time, title: title, server: server)
            case .delete(let id, let time, _): return .delete(itemId: id, time: time, server: server)
            }
        }
    }

    /// The server signed in now, by its identity.
    var currentServer: @MainActor () -> String? = {
        BookmarkQueue.owner(server: AppStorageKeys.string(AppStorageKeys.absSignedInServer).map(ABSServerScope.identity(of:)),
                            user: AppStorageKeys.string(AppStorageKeys.absSignedInUser))
    }

    /// Whose an operation is: the server and the account signed in there.
    nonisolated static func owner(server: String?, user: String?) -> String? {
        server
    }

    /// The operations that wait because nobody knows whose they are.
    func unplacedCount(changes: [Int], open: Bool) -> Int { 0 }

    private let opsKey = AppStorageKeys.pendingBookmarkOps
    /// Where a refusal is said; a witness hands in its own.
    var history: any SyncHistoryStoring = SyncHistoryStore.shared
    /// Hears the operations a run refused for good and kept; the session
    /// lays them into the notices, a witness hands in its own.
    var onRefused: (@MainActor ([Operation]) -> Void)?

    /// The operations the server refused for good, kept on this device.
    /// Read by the rule of unreadable stores: an unreadable list is kept
    /// aside, never read as empty and written over.
    func refusedOps() -> [Operation] {
        CorruptStore.load([Operation].self, defaultsKey: AppStorageKeys.refusedBookmarkOps,
                          defaults: store, label: "refused bookmarks").value ?? []
    }
    /// The offline copy of the server's list, one entry per title in rows;
    /// it leaves with its book (`CarrierRowStores.cleanupPerBookRows`).
    private var cacheRows: BookmarkCacheRows { BookmarkCacheRows.matching(store) }

    /// Where the queue is kept: the app's settings, or the ones a test hands in.
    private let store: UserDefaults

    init(store: UserDefaults = .standard) { self.store = store }

    // MARK: - Pending-Ops

    /// Two bookmark times name the same bookmark when their whole seconds
    /// match; a time the device cannot count matches none.
    nonisolated static func sameSecond(_ a: Double, _ b: Double) -> Bool {
        guard let x = WholeNumber.of(a), let y = WholeNumber.of(b) else { return false }
        return x == y
    }

    func enqueue(_ op: Operation) {
        // An operation goes only to the server it was made under.
        let op = op.server == nil ? op.under(currentServer()) : op
        var ops = pendingOps()
        // A bookmark created offline and deleted again offline cancels out.
        // Drop both ops instead of sending them.
        if case .delete(let itemId, let time, _) = op,
           let idx = ops.lastIndex(where: {
               if case .create(let cid, let ctime, _, _) = $0 { return cid == itemId && Self.sameSecond(ctime, time) }
               return false
           }) {
            ops.remove(at: idx)
            save(ops)
            return
        }
        ops.append(op)
        save(ops)
    }

    /// Queues an operation whose request failed with `error`; says whether
    /// it waits. One of a sign-in that was replaced does not, as a stand
    /// (`SyncQueue`).
    @discardableResult
    func enqueue(_ op: Operation, after error: Error) -> Bool {
        guard !(error is SignInLeft) else {
            Logger.library.notice("bookmark op not queued: it belongs to a sign-in that was replaced")
            return false
        }
        enqueue(op)
        return true
    }

    /// Unread is not empty. These are bookmarks the user made and
    /// the server has not seen yet.
    private var readFailed = false

    /// The queue as stored, rescued where it does not read. An aside an
    /// earlier read left and no rescue took is rescued first, before a new
    /// failure replaces it, and its entries come before the stored ones.
    /// A queue that does not read lies aside whole (`CorruptStore.load`)
    /// and is rescued entry by entry: what this build reads stays queued,
    /// the rest is kept raw (`unreadableOps`). Every read tries those raw
    /// entries again; one that reads now joins the queue once.
    func pendingOps() -> [Operation] {
        let earlier = rescueAside()
        let outcome = CorruptStore.load([Operation].self, defaultsKey: opsKey,
                                        defaults: store, label: "bookmark queue")
        readFailed = outcome.blocksEmptySave
        var ops = outcome.value ?? []
        var changed = false
        if outcome.blocksEmptySave, let rescued = rescueAside() {
            // Everything of the unreadable queue is kept, aside and raw;
            // writing the rescued queue loses nothing.
            ops = rescued
            readFailed = false
            changed = true
        }
        if let earlier {
            ops = earlier.filter { !ops.contains($0) } + ops
            changed = true
        }
        let remnants = unreadableOps()
        var still: [Data] = []
        for raw in remnants {
            // bearable, because an entry that does not read stays kept raw and is tried on the next read
            if let op = try? JSONDecoder().decode(Operation.self, from: raw) {
                ops.append(op)
            } else {
                still.append(raw)
            }
        }
        // An operation stored before operations named their server belongs
        // to the server it is first read under.
        if let server = currentServer(), ops.contains(where: { $0.server == nil }) {
            ops = ops.map { $0.server == nil ? $0.under(server) : $0 }
            changed = true
        }
        if changed || still.count != remnants.count { save(ops) }
        if still.count != remnants.count {
            AppStorageKeys.set(still.isEmpty ? nil : still, for: AppStorageKeys.unreadableBookmarkOps, in: store)
        }
        return ops
    }

    /// Rescues the queue lying aside unless this same one was rescued
    /// before: its unreadable entries join the kept raw ones (a body that
    /// is no list is kept whole), it is marked as rescued, and the sync
    /// history says so once. Answers its readable entries, nil when there
    /// was nothing new to rescue.
    private func rescueAside() -> [Operation]? {
        let defaults = store
        guard let raw = defaults.data(forKey: CorruptStore.asideKey(opsKey)) else { return nil }
        let token = String(ContentToken.of([raw.base64EncodedString()]))
        guard defaults.string(forKey: AppStorageKeys.rescuedBookmarkAside) != token else { return nil }
        let rescue = Self.rescued(from: raw)
        let kept = rescue?.unreadable ?? [raw]
        if !kept.isEmpty {
            AppStorageKeys.set(unreadableOps() + kept, for: AppStorageKeys.unreadableBookmarkOps, in: store)
        }
        AppStorageKeys.set(token, for: AppStorageKeys.rescuedBookmarkAside, in: store)
        let ops = rescue?.ops ?? []
        Logger.library.error("bookmark queue rescued: \(ops.count) entries read, \(kept.count) kept raw")
        history.append(SyncHistory.entry(
            service: .absProgress, direction: .up, counters: [], duration: 0,
            guardNote: Self.rescueNote(read: ops.count, kept: kept.count),
            deviceId: SyncHistoryStore.entryDeviceId))
        return ops
    }

    /// The line of a rescue in the sync history. Pure.
    nonisolated static func rescueNote(read: Int, kept: Int) -> String {
        guard read > 0 else {
            return String(localized: "The bookmarks waiting to be sent could not be read. They stay on this device and are not sent for now.")
        }
        return String(localized: "Some bookmarks waiting to be sent could not be read. \(read) bookmarks will be sent; \(kept) stay on this device.")
    }

    private func save(_ ops: [Operation]) {
        guard CorruptStore.maySave(isEmpty: ops.isEmpty, afterCorruptRead: readFailed) else {
            Logger.library.error("bookmark queue NOT saved: the stored queue was unreadable and this state is empty")
            return
        }
        // A queue that does not encode is not written: the write of nothing
        // would empty the stored queue.
        do {
            AppStorageKeys.set(try JSONEncoder().encode(ops), for: opsKey, in: store)
        } catch {
            Logger.library.error("bookmark queue NOT saved: it does not encode")
            return
        }
        readFailed = false
    }

    private var flushInFlight = false

    /// Sends pending ops in original order. If one fails, it and all FOLLOWING
    /// ops of the same book stay queued (per-book order is preserved); ops of
    /// other books are still attempted. The queue is read again at the end:
    /// an op queued while the flush waited on the network stays, and only
    /// what reached the server leaves.
    func flush(provider: any AudioProvider) async {
        guard !flushInFlight else { return }
        flushInFlight = true
        defer { flushInFlight = false }

        let ops = pendingOps()
        guard !ops.isEmpty else { return }
        var failedItemIds: Set<String> = []
        var sent: [Operation] = []
        var refused: [Operation] = []
        // Kept as refused already, but still queued (the queue could not be
        // written after they were kept): never sent again, and they leave
        // the queue with this flush.
        let keptBefore = refusedOps()
        let stillQueued = ops.filter { keptBefore.contains($0) }

        // Only what was made under the server signed in now goes to it; the
        // operations of another server wait for theirs.
        let server = currentServer()
        for op in Self.toSend(pending: ops, refused: keptBefore) where op.server == server {
            guard !failedItemIds.contains(op.itemId) else { continue }
            do {
                switch op {
                case .create(let itemId, let time, let title, _):
                    try await provider.createBookmark(itemId: itemId, time: time, title: title)
                case .delete(let itemId, let time, _):
                    try await provider.deleteBookmark(itemId: itemId, time: time)
                }
                sent.append(op)
            } catch {
                // A delete the server answers with "not there" (404, 410)
                // is done: the bookmark is gone there. Kept, it stood at the
                // head of the queue for good and held every later bookmark
                // of its book.
                if case .delete = op, Self.deleteIsDone(status: (error as? ReportedStatus)?.reportedStatus) {
                    Logger.library.notice("bookmark delete done: the server no longer holds it")
                    sent.append(op)
                    continue
                }
                // A refusal for good (another 4xx than sign-in, absence or a
                // pause): the operation stays on this device, is not sent
                // again and holds no later bookmark of its book, and the
                // sync history says so once. Nothing is thrown away.
                if Self.refusedForGood(status: (error as? ReportedStatus)?.reportedStatus) {
                    Logger.library.notice("bookmark op refused for good, kept on the device: \(FailureReason.of(error), privacy: .public)")
                    refused.append(op)
                    continue
                }
                // It stays queued, and so does everything after it for
                // this book; the next flush tries again.
                Logger.library.notice("bookmark op stays queued: \(FailureReason.of(error), privacy: .public)")
                failedItemIds.insert(op.itemId)
            }
        }
        // First keep the refused, then write the queue without them: written
        // the other way round, a keep that failed lost them for good. A keep
        // that fails leaves them queued; they are refused again next time.
        let kept = refused.isEmpty || keepRefused(refused)
        let queued = pendingOps().filter { !stillQueued.contains($0) }
        save(Self.pendingAfterFlush(current: queued, sent: sent, refused: refused, refusedKept: kept))
        guard !refused.isEmpty, kept else { return }
        history.append(SyncHistory.entry(
            service: .absProgress, direction: .up, counters: [], duration: 0,
            error: String(localized: "The server refused a bookmark made on this device. It stays on this device and is not sent again."),
            deviceId: SyncHistoryStore.entryDeviceId))
        // The sync history shows only in builds from Xcode; Notices shows
        // everywhere, once per refused bookmark.
        onRefused?(refused)
    }

    /// Whether a refusal is for good: a 4xx that is no sign-in (401, 403),
    /// no absence (404, 410), no pause (429) and no timeout (408). Asking
    /// again gets the same answer. Pure.
    nonisolated static func refusedForGood(status: Int?) -> Bool {
        guard let status, (400...499).contains(status), status != 408 else { return false }
        return StatusMeaning.from(status: status) == .server
    }

    /// The refused operations join the ones kept before. Answers whether
    /// they are kept: read back, every one of them stands in the list.
    private func keepRefused(_ ops: [Operation]) -> Bool {
        // A list kept before that does not read goes aside first, so the
        // write that follows keeps it recoverable instead of replacing it.
        CorruptStore.setAsideUnreadable([Operation].self, defaultsKey: AppStorageKeys.refusedBookmarkOps,
                                        defaults: store, label: "refused bookmarks")
        // bearable, because a failure is said in its line and the refused stay queued
        guard let data = try? JSONEncoder().encode(refusedOps() + ops) else {
            Logger.library.error("refused bookmarks not kept: the list did not encode, they stay queued")
            return false
        }
        AppStorageKeys.set(data, for: AppStorageKeys.refusedBookmarkOps, in: store)
        let back = refusedOps()
        return ops.allSatisfy { back.contains($0) }
    }

    /// Removes the refused bookmark at `time` of `itemId` on this device; the
    /// server never held it, so nothing is sent. False when none stands there.
    func forgetRefused(itemId: String, time: Double) -> Bool {
        guard let rest = Self.withoutRefused(refusedOps(), itemId: itemId, time: time) else { return false }
        // A list that does not encode is not written: the write of nothing
        // would forget every refused bookmark, not only this one.
        do {
            AppStorageKeys.set(try JSONEncoder().encode(rest), for: AppStorageKeys.refusedBookmarkOps, in: store)
        } catch {
            Logger.library.error("bookmark refused list NOT saved: it does not encode")
            return false
        }
        return true
    }

    /// The rescue of an unreadable queue: the stored field read as a JSON
    /// list, each entry decoded on its own. The readable ones come back in
    /// their order, the unreadable ones raw, each on its own. Nil when the
    /// field is no list at all. Pure.
    nonisolated static func rescued(from data: Data) -> (ops: [Operation], unreadable: [Data])? {
        // bearable, because a body that is no JSON is no list and is kept whole by the caller
        guard let entries = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [Any] else {
            return nil
        }
        var ops: [Operation] = []
        var unreadable: [Data] = []
        for entry in entries {
            // bearable, because an element of a parsed JSON list always serializes again
            guard let raw = try? JSONBody.data(entry, options: [.fragmentsAllowed]) else { continue }
            // bearable, because an entry that does not read is kept raw
            if let op = try? JSONDecoder().decode(Operation.self, from: raw) {
                ops.append(op)
            } else {
                unreadable.append(raw)
            }
        }
        return (ops, unreadable)
    }

    /// The entries this build could not read, raw, each on its own.
    func unreadableOps() -> [Data] {
        store.array(forKey: AppStorageKeys.unreadableBookmarkOps) as? [Data] ?? []
    }

    /// Whether a refused delete is done all the same: the server says the
    /// bookmark is not there. Pure.
    nonisolated static func deleteIsDone(status: Int?) -> Bool {
        status.map { StatusMeaning.from(status: $0).isAbsence } ?? false
    }

    /// The queue after a flush: what is stored now, less the ops that reached
    /// the server. An op queued while the flush waited stays. A create that
    /// reached the server but was cancelled meanwhile by a delete (the queue
    /// dropped both) left the server holding the bookmark, so its delete is
    /// queued in its place. Pure, so it needs no actor.
    /// The queue after a flush with refusals: the refused operations leave
    /// it only when they were kept (`refusedKept`); otherwise they stay
    /// queued, so nothing is lost. Pure.
    nonisolated static func pendingAfterFlush(current: [Operation], sent: [Operation], refused: [Operation],
                                              refusedKept: Bool) -> [Operation] {
        var out = current
        for op in refused where refusedKept {
            if let index = out.firstIndex(of: op) { out.remove(at: index) }
        }
        return afterFlush(current: out, sent: sent)
    }

    /// What a flush sends: an operation already kept as refused is not sent
    /// again, also when the queue could not be written after it was kept.
    /// Pure.
    nonisolated static func toSend(pending: [Operation], refused: [Operation]) -> [Operation] {
        pending.filter { !refused.contains($0) }
    }

    /// The bookmarks a book's sheet shows: the server's last list, the
    /// queued changes, and the bookmarks made here that the server refused,
    /// like any other, each once by its second. Pure.
    nonisolated static func shown(cached: [ABSBookmark], pending: [Operation], refused: [Operation],
                                  itemId: String) -> [ABSBookmark] {
        var bookmarks = cached
        func add(_ id: String, _ time: Double, _ title: String) {
            guard !bookmarks.contains(where: { sameSecond($0.time, time) }) else { return }
            bookmarks.append(ABSBookmark(libraryItemId: id, title: title, time: time, createdAt: nil))
        }
        for case .create(let id, let time, let title, _) in refused where id == itemId {
            add(id, time, title)
        }
        for op in pending where op.itemId == itemId {
            switch op {
            case .create(let id, let time, let title, _):
                add(id, time, title)
            case .delete(_, let time, _):
                bookmarks.removeAll { sameSecond($0.time, time) }
            }
        }
        return bookmarks.sorted { $0.time < $1.time }
    }

    /// The refused operations without the refused bookmark at `time` of
    /// `itemId`; nil when no refused bookmark stands there. Deleting it
    /// removes it here only: the server never held it. Pure.
    nonisolated static func withoutRefused(_ refused: [Operation], itemId: String, time: Double) -> [Operation]? {
        guard let index = refused.firstIndex(where: {
            if case .create(let id, let at, _, _) = $0 { return id == itemId && sameSecond(at, time) }
            return false
        }) else { return nil }
        var rest = refused
        rest.remove(at: index)
        return rest
    }

    nonisolated static func afterFlush(current: [Operation], sent: [Operation]) -> [Operation] {
        var out = current
        for op in sent {
            if let index = out.firstIndex(of: op) {
                out.remove(at: index)
            } else if case .create(let itemId, let time, _, let server) = op {
                out.append(.delete(itemId: itemId, time: time, server: server))
            }
        }
        return out
    }

    // MARK: - Offline cache of the server list

    func cache(_ bookmarks: [ABSBookmark], forItemId itemId: String) {
        cacheRows.setEntry(CarrierRowsSpec.entryOwner, itemId, bookmarks)
    }

    func cachedBookmarks(forItemId itemId: String) -> [ABSBookmark] {
        cacheRows.entry(CarrierRowsSpec.entryOwner, itemId) ?? []
    }

    /// Cache + pending ops combined: what the user should see offline as the
    /// current state (optimistic).
    /// The refused bookmarks of the book stand there like any other, so
    /// they can be seen and deleted.
    func effectiveBookmarks(forItemId itemId: String) -> [ABSBookmark] {
        Self.shown(cached: cachedBookmarks(forItemId: itemId), pending: pendingOps(), refused: refusedOps(),
                   itemId: itemId)
    }
}
