// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A bookmark queue of a test's own: its own settings and history, and no
/// server signed in unless the test names one.
@MainActor
struct OwnBookmarkQueue {
    final class RecordingHistory: SyncHistoryStoring {
        var entries: [SyncHistoryEntry] = []
        var lastChecked: [String: Date] = [:]
        func append(_ entry: SyncHistoryEntry) { entries.append(entry) }
        func noteChecked(_ service: SyncHistoryEntry.Service, at date: Date) { lastChecked[service.rawValue] = date }
    }

    let own: OwnDefaults
    let history = RecordingHistory()
    let queue: BookmarkQueue

    init(store: UserDefaults? = nil) {
        own = OwnDefaults()
        queue = BookmarkQueue(store: store ?? own.defaults)
        queue.history = history
        queue.currentServer = { nil }
    }

    var defaults: UserDefaults { own.defaults }

    func remove() { own.remove() }
}

/// The offline bookmark queue through its own interface: what it keeps, what
/// a flush sends, and what the server refused.
@MainActor
struct BookmarkQueueTests {
    private let itemId = "bookmark-test-item"

    /// A source whose create waits a turn and then runs a hook: the queue
    /// changes while a flush waits on the network, as it does when the
    /// person adds or removes a bookmark during a slow flush.
    final class HookProvider: AudioProvider {
        var providerId: String { "bookmark-hook" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        var onCreate: ((Double) -> Void)?
        var created: [Double] = []
        /// The server's answer to a create or a delete, thrown as the client throws it.
        var createFails: Error?
        var deleteFails: Error?
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            throw NSError(domain: "bookmark-hook", code: 404)
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {
            await Task.yield()
            let hook = onCreate
            onCreate = nil
            hook?(time)
            if let createFails { throw createFails }
            created.append(time)
        }
        func deleteBookmark(itemId: String, time: Double) async throws {
            if let deleteFails { throw deleteFails }
        }
    }

    @Test("a bookmark the server refuses for good stays on the device, is not sent again, holds no other, and is said once in the sync history")
    func aBookmarkRefusedForGoodStaysHome() async {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        rig.queue.enqueue(.delete(itemId: itemId, time: 5))
        rig.queue.enqueue(.create(itemId: itemId, time: 30, title: "after"))
        let provider = HookProvider()
        provider.deleteFails = APIError.http(400, "")
        await rig.queue.flush(provider: provider)
        #expect(rig.queue.pendingOps().isEmpty, "the refused delete is no longer sent, the create after it went")
        #expect(provider.created == [30], "the book is not held behind a refused bookmark")
        #expect(rig.queue.refusedOps() == [.delete(itemId: itemId, time: 5)], "nothing is thrown away: it stays on the device")
        #expect(rig.history.entries.count == 1, "one line in the sync history: \(rig.history.entries.count)")
        #expect(rig.history.entries.first?.error != nil)
        await rig.queue.flush(provider: provider)
        #expect(rig.history.entries.count == 1, "a refused bookmark is not sent again, so no second line")
    }

    @Test("a refusal that can pass keeps the bookmark queued", arguments: [401, 403, 408, 429, 503])
    func aRefusalThatCanPassKeepsItQueued(status: Int) async {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        rig.queue.enqueue(.delete(itemId: itemId, time: 7))
        let provider = HookProvider()
        provider.deleteFails = APIError.http(status, "")
        await rig.queue.flush(provider: provider)
        #expect(rig.queue.pendingOps() == [.delete(itemId: itemId, time: 7)])
        #expect(rig.queue.refusedOps().isEmpty)
        #expect(rig.history.entries.isEmpty)
    }

    @Test("a queue an earlier run left aside goes out before a refusal is kept, and neither loses the other")
    func aRefusedBookmarkOverALeftoverAside() async throws {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        let leftover = try JSONEncoder().encode([BookmarkQueue.Operation.create(itemId: "leftover", time: 1, title: "leftover")])
        rig.defaults.set(leftover, forKey: CorruptStore.asideKey(AppStorageKeys.pendingBookmarkOps))
        rig.queue.enqueue(.delete(itemId: itemId, time: 5))
        rig.queue.enqueue(.create(itemId: itemId, time: 30, title: "after"))
        let provider = HookProvider()
        provider.deleteFails = APIError.http(400, "")
        await rig.queue.flush(provider: provider)
        #expect(provider.created == [1, 30], "the leftover entry goes first, the create after the refusal still goes")
        #expect(rig.queue.refusedOps() == [.delete(itemId: itemId, time: 5)])
        #expect(rig.queue.pendingOps().isEmpty)
    }

    /// Each refusal is heard once, so Notices says it once per bookmark; a
    /// refused bookmark is not sent again.
    @Test("each bookmark refused for good is heard once, a second run hears none")
    func eachRefusalIsHeardOnce() async {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        let other = itemId + "-other"
        var heard: [[BookmarkQueue.Operation]] = []
        rig.queue.onRefused = { heard.append($0) }
        rig.queue.enqueue(.delete(itemId: itemId, time: 5))
        rig.queue.enqueue(.delete(itemId: other, time: 9))
        let provider = HookProvider()
        provider.deleteFails = APIError.http(400, "")
        await rig.queue.flush(provider: provider)
        #expect(heard == [[.delete(itemId: itemId, time: 5), .delete(itemId: other, time: 9)]], "heard: \(heard)")
        await rig.queue.flush(provider: provider)
        #expect(heard.count == 1, "a refused bookmark was heard again")
    }

    @Test("the app's flush lays each refused bookmark into Notices")
    func theSessionSaysThemInNotices() async throws {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        let folder = try OwnFolder()
        defer { folder.remove() }
        let notices = PlaybackNotices(ablage: Ablage(directory: folder.url), identity: { nil })
        let sync = SyncQueue(storage: SyncQueueRowStorage(database: folder.database()), defaults: rig.defaults)
        rig.queue.enqueue(.create(itemId: itemId, time: 5, title: "a"))
        rig.queue.enqueue(.create(itemId: itemId, time: 9, title: "b"))
        let provider = HookProvider()
        provider.createFails = APIError.http(400, "")
        await AppHousekeeping.flushQueues(provider: provider, sync: sync, bookmarks: rig.queue, notices: notices)
        #expect(notices.log.map(\.kind) == [.bookmarkRefused, .bookmarkRefused], "lines: \(notices.log.map(\.kind))")
    }

    @Test("Created offline + deleted offline cancel each other out")
    func createThenDeleteCancelsOut() {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        rig.queue.enqueue(.create(itemId: itemId, time: 42.4, title: "Test"))
        rig.queue.enqueue(.delete(itemId: itemId, time: 42.9))
        #expect(rig.queue.pendingOps().isEmpty)
    }

    @Test("A pending create appears optimistically in the effective list")
    func effectiveMergesPendingCreate() {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        rig.queue.cache([ABSBookmark(libraryItemId: itemId, title: "Server", time: 10, createdAt: nil)], forItemId: itemId)
        rig.queue.enqueue(.create(itemId: itemId, time: 20, title: "Offline"))
        #expect(rig.queue.effectiveBookmarks(forItemId: itemId).map(\.title) == ["Server", "Offline"])
    }

    @Test("A pending delete filters the cached server entry out")
    func effectiveFiltersPendingDelete() {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        rig.queue.cache([ABSBookmark(libraryItemId: itemId, title: "Server", time: 10, createdAt: nil)], forItemId: itemId)
        rig.queue.enqueue(.delete(itemId: itemId, time: 10))
        #expect(rig.queue.effectiveBookmarks(forItemId: itemId).isEmpty)
        // The delete stays as an op (no matching pending create).
        #expect(rig.queue.pendingOps() == [.delete(itemId: itemId, time: 10)])
    }

    @Test("The order of the ops is preserved")
    func preservesOrder() {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        rig.queue.enqueue(.create(itemId: itemId, time: 2, title: "B"))
        rig.queue.enqueue(.create(itemId: itemId, time: 1, title: "A"))
        #expect(rig.queue.pendingOps() == [.create(itemId: itemId, time: 2, title: "B"), .create(itemId: itemId, time: 1, title: "A")])
    }

    // MARK: - The flush and what arrives while it waits

    @Test("a delete the server answers with 404 or 410 is done: the bookmark is gone there, and the book is not held",
          arguments: [404, 410])
    func aGoneBookmarkIsADoneDelete(status: Int) async {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        rig.queue.enqueue(.delete(itemId: itemId, time: 5))
        rig.queue.enqueue(.create(itemId: itemId, time: 30, title: "after"))
        let provider = HookProvider()
        provider.deleteFails = APIError.http(status, "")
        await rig.queue.flush(provider: provider)
        #expect(rig.queue.pendingOps().isEmpty, "the delete is done, the create after it went out")
        #expect(rig.queue.refusedOps().isEmpty, "a delete that is done is no refusal")
        #expect(provider.created == [30], "the book is not held behind a bookmark that is gone")
    }

    @Test("a delete that failed otherwise stays queued and holds the later bookmarks of its book, not those of another")
    func aFailedDeleteHoldsItsBook() async {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        rig.queue.enqueue(.delete(itemId: itemId, time: 5))
        rig.queue.enqueue(.create(itemId: itemId, time: 30, title: "after"))
        rig.queue.enqueue(.create(itemId: "another", time: 60, title: "elsewhere"))
        let provider = HookProvider()
        provider.deleteFails = APIError.http(500, "")
        await rig.queue.flush(provider: provider)
        #expect(rig.queue.pendingOps() == [.delete(itemId: itemId, time: 5), .create(itemId: itemId, time: 30, title: "after")])
        #expect(provider.created == [60])
    }

    @Test("the rule after sending: only what arrived goes; new things stay; a create that was sent and meanwhile cancelled becomes a delete")
    func theRuleAfterAFlush() {
        let a = BookmarkQueue.Operation.create(itemId: itemId, time: 10, title: "A")
        let b = BookmarkQueue.Operation.create(itemId: itemId, time: 20, title: "B")
        let failed = BookmarkQueue.Operation.create(itemId: "other", time: 5, title: "C")
        #expect(BookmarkQueue.afterFlush(current: [failed, a, b], sent: [a]) == [failed, b])
        #expect(BookmarkQueue.afterFlush(current: [], sent: [a]) == [.delete(itemId: itemId, time: 10)],
                "the server holds a bookmark the person removed meanwhile")
        let gone = BookmarkQueue.Operation.delete(itemId: itemId, time: 30)
        #expect(BookmarkQueue.afterFlush(current: [gone], sent: [gone]).isEmpty)
    }

    @Test("a bookmark created during sending survives the flush")
    func aBookmarkQueuedDuringAFlushSurvives() async {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        rig.queue.enqueue(.create(itemId: itemId, time: 10, title: "first"))
        let provider = HookProvider()
        provider.onCreate = { [queue = rig.queue, itemId = itemId] _ in
            queue.enqueue(.create(itemId: itemId, time: 20, title: "during"))
        }
        await rig.queue.flush(provider: provider)
        #expect(provider.created == [10], "the precondition: the first one was sent while the second arrived")
        #expect(rig.queue.pendingOps() == [.create(itemId: itemId, time: 20, title: "during")])
    }

    @Test("a deletion during the sending of the same create reaches the server as a deletion")
    func aDeleteDuringTheSendBecomesADelete() async {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        rig.queue.enqueue(.create(itemId: itemId, time: 10, title: "first"))
        let provider = HookProvider()
        provider.onCreate = { [queue = rig.queue, itemId = itemId] time in
            queue.enqueue(.delete(itemId: itemId, time: time))
        }
        await rig.queue.flush(provider: provider)
        #expect(provider.created == [10])
        #expect(rig.queue.pendingOps() == [.delete(itemId: itemId, time: 10)])
    }

    @Test("a bookmark made under one server goes only to that server")
    func anOperationGoesOnlyToItsServer() async {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        let provider = HookProvider()
        rig.queue.currentServer = { "server-a" }
        rig.queue.enqueue(.create(itemId: itemId, time: 30, title: "a"))
        rig.queue.currentServer = { "server-b" }
        await rig.queue.flush(provider: provider)
        #expect(provider.created.isEmpty, "a bookmark of server A went to server B")
        rig.queue.currentServer = { "server-a" }
        await rig.queue.flush(provider: provider)
        #expect(provider.created == [30], "back at its server the bookmark did not go")
    }

    @Test("a bookmark stored before bookmarks named their server belongs to the server it is first read under")
    func anOldOperationBelongsToTheFirstServer() async {
        let rig = OwnBookmarkQueue()
        defer { rig.remove() }
        // The stored form of an older build: no server in the operation.
        let old = Data(#"[{"create":{"itemId":"bookmark-test-item","time":40,"title":"old"}}]"#.utf8)
        rig.defaults.set(old, forKey: AppStorageKeys.pendingBookmarkOps)
        let provider = HookProvider()
        rig.queue.currentServer = { "server-a" }
        _ = rig.queue.pendingOps()
        rig.queue.currentServer = { "server-b" }
        await rig.queue.flush(provider: provider)
        #expect(provider.created.isEmpty, "an old bookmark went to a server it was never read under")
        rig.queue.currentServer = { "server-a" }
        await rig.queue.flush(provider: provider)
        #expect(provider.created == [40])
    }
}
#endif
