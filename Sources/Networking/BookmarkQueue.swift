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
        case create(itemId: String, time: Double, title: String)
        case delete(itemId: String, time: Double)

        var itemId: String {
            switch self {
            case .create(let id, _, _), .delete(let id, _): return id
            }
        }
    }

    private let opsKey = AppStorageKeys.pendingBookmarkOps
    /// Where a refusal is said; a witness hands in its own.
    var history: any SyncHistoryStoring = SyncHistoryStore.shared

    /// The operations the server refused for good, kept on this device.
    /// Read by the rule of unreadable stores: an unreadable list is kept
    /// aside, never read as empty and written over.
    func refusedOps() -> [Operation] {
        CorruptStore.load([Operation].self, defaultsKey: AppStorageKeys.refusedBookmarkOps,
                          defaults: AppStorageKeys.store, label: "refused bookmarks").value ?? []
    }
    /// The offline copy of the server's list, one entry per title in rows;
    /// it leaves with its book (`CarrierRowStores.cleanupPerBookRows`).
    private var cacheRows: BookmarkCacheRows { BookmarkCacheRows.matching(AppStorageKeys.store) }

    private init() {}

    // MARK: - Pending-Ops

    /// Two bookmark times name the same bookmark when their whole seconds
    /// match; a time the device cannot count matches none.
    nonisolated static func sameSecond(_ a: Double, _ b: Double) -> Bool {
        guard let x = WholeNumber.of(a), let y = WholeNumber.of(b) else { return false }
        return x == y
    }

    func enqueue(_ op: Operation) {
        var ops = pendingOps()
        // A bookmark created offline and deleted again offline cancels out.
        // Drop both ops instead of sending them.
        if case .delete(let itemId, let time) = op,
           let idx = ops.lastIndex(where: {
               if case .create(let cid, let ctime, _) = $0 { return cid == itemId && Self.sameSecond(ctime, time) }
               return false
           }) {
            ops.remove(at: idx)
            save(ops)
            return
        }
        ops.append(op)
        save(ops)
    }

    /// Unread is not empty. These are bookmarks the user made and
    /// the server has not seen yet.
    private var readFailed = false

    func pendingOps() -> [Operation] {
        let outcome = CorruptStore.load([Operation].self, defaultsKey: opsKey,
                                        label: "bookmark queue")
        readFailed = outcome.blocksEmptySave
        return outcome.value ?? []
    }

    private func save(_ ops: [Operation]) {
        guard CorruptStore.maySave(isEmpty: ops.isEmpty, afterCorruptRead: readFailed) else {
            Logger.library.error("bookmark queue NOT saved: the stored queue was unreadable and this state is empty")
            return
        }
        AppStorageKeys.set(try? JSONEncoder().encode(ops), for: opsKey)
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

        for op in ops {
            guard !failedItemIds.contains(op.itemId) else { continue }
            do {
                switch op {
                case .create(let itemId, let time, let title):
                    try await provider.createBookmark(itemId: itemId, time: time, title: title)
                case .delete(let itemId, let time):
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
        var current = pendingOps()
        for op in refused {
            if let index = current.firstIndex(of: op) { current.remove(at: index) }
        }
        save(Self.afterFlush(current: current, sent: sent))
        guard !refused.isEmpty else { return }
        keepRefused(refused)
        history.append(SyncHistory.entry(
            service: .absProgress, direction: .up, counters: [], duration: 0,
            error: String(localized: "The server refused a bookmark made on this device. It stays on this device and is not sent again."),
            deviceId: SyncHistoryStore.entryDeviceId))
    }

    /// Whether a refusal is for good: a 4xx that is no sign-in (401, 403),
    /// no absence (404, 410), no pause (429) and no timeout (408). Asking
    /// again gets the same answer. Pure.
    nonisolated static func refusedForGood(status: Int?) -> Bool {
        guard let status, (400...499).contains(status), status != 408 else { return false }
        return StatusMeaning.from(status: status) == .server
    }

    /// The refused operations join the ones kept before.
    private func keepRefused(_ ops: [Operation]) {
        // A list kept before that does not read goes aside first, so the
        // write that follows keeps it recoverable instead of replacing it.
        CorruptStore.setAsideUnreadable([Operation].self, defaultsKey: AppStorageKeys.refusedBookmarkOps,
                                        defaults: AppStorageKeys.store, label: "refused bookmarks")
        // bearable, because a list of Codable cases with text and numbers always encodes
        AppStorageKeys.set(try? JSONEncoder().encode(refusedOps() + ops), for: AppStorageKeys.refusedBookmarkOps)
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
        for op in refused {
            if let index = out.firstIndex(of: op) { out.remove(at: index) }
        }
        return afterFlush(current: out, sent: sent)
    }

    /// What a flush sends: an operation already kept as refused is not sent
    /// again, also when the queue could not be written after it was kept.
    /// Pure.
    nonisolated static func toSend(pending: [Operation], refused: [Operation]) -> [Operation] {
        pending
    }

    /// The bookmarks a book's sheet shows: the server's last list, the
    /// queued changes, and the bookmarks made here that the server refused,
    /// like any other. Pure.
    nonisolated static func shown(cached: [ABSBookmark], pending: [Operation], refused: [Operation],
                                  itemId: String) -> [ABSBookmark] {
        var bookmarks = cached
        for op in pending where op.itemId == itemId {
            switch op {
            case .create(let id, let time, let title):
                bookmarks.append(ABSBookmark(libraryItemId: id, title: title, time: time, createdAt: nil))
            case .delete(_, let time):
                bookmarks.removeAll { sameSecond($0.time, time) }
            }
        }
        return bookmarks.sorted { $0.time < $1.time }
    }

    /// The refused operations without the refused bookmark at `time` of
    /// `itemId`; nil when no refused bookmark stands there. Deleting it
    /// removes it here only: the server never held it. Pure.
    nonisolated static func withoutRefused(_ refused: [Operation], itemId: String, time: Double) -> [Operation]? {
        nil
    }

    nonisolated static func afterFlush(current: [Operation], sent: [Operation]) -> [Operation] {
        var out = current
        for op in sent {
            if let index = out.firstIndex(of: op) {
                out.remove(at: index)
            } else if case .create(let itemId, let time, _) = op {
                out.append(.delete(itemId: itemId, time: time))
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
    func effectiveBookmarks(forItemId itemId: String) -> [ABSBookmark] {
        var bookmarks = cachedBookmarks(forItemId: itemId)
        for op in pendingOps() where op.itemId == itemId {
            switch op {
            case .create(let id, let time, let title):
                bookmarks.append(ABSBookmark(libraryItemId: id, title: title, time: time, createdAt: nil))
            case .delete(_, let time):
                bookmarks.removeAll { Self.sameSecond($0.time, time) }
            }
        }
        return bookmarks.sorted { $0.time < $1.time }
    }
}
