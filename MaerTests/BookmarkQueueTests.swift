// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The suites of the one bookmark queue: they share its stored operations
/// and its answer for the server, so every test runs after the other, also
/// across the two suites.
@Suite(.serialized)
enum BookmarkQueueSuites {}

extension BookmarkQueueSuites {
/// Tests for the offline bookmark queue: cancelling of Create+Delete,
/// optimistic view (cache + pending) and order preservation.
/// Pure logic without network. Flush() is deliberately not tested here.
@MainActor
final class BookmarkQueueTests {
    private let itemId = "bookmark-test-item"
    /// What the app's queue held when the case began; every key of it comes
    /// back after the case, an absent one as absent.
    private let kept: [String: Any?]

    init() {
        kept = Dictionary(uniqueKeysWithValues: Self.queueKeys.map { ($0, UserDefaults.standard.object(forKey: $0)) })
    }

    isolated deinit {
        for (key, value) in kept {
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    /// The queue uses UserDefaults. Every key of it is cleared before every
    /// test, the queue lying aside and its raw remnants among them: what an
    /// earlier run left there would be read as queued.
    private func reset() {
        for key in Self.queueKeys { UserDefaults.standard.removeObject(forKey: key) }
        BookmarkQueue.shared.cache([], forItemId: itemId)
        // No server signed in, whatever another suite running beside this
        // one signed in: the operations here name none.
        BookmarkQueue.shared.currentServer = { nil }
    }

    final class RecordingHistory: SyncHistoryStoring {
        var entries: [SyncHistoryEntry] = []
        var lastChecked: [String: Date] = [:]
        func append(_ entry: SyncHistoryEntry) { entries.append(entry) }
        func noteChecked(_ service: SyncHistoryEntry.Service, at date: Date) { lastChecked[service.rawValue] = date }
    }

    @Test("a bookmark the server refuses for good stays on the device, is not sent again, holds no other, and is said once in the sync history")
    func aBookmarkRefusedForGoodStaysHome() async {
        reset()
        defer { reset() }
        let history = RecordingHistory()
        let kept = BookmarkQueue.shared.history
        BookmarkQueue.shared.history = history
        defer { BookmarkQueue.shared.history = kept }
        BookmarkQueue.shared.enqueue(.delete(itemId: itemId, time: 5))
        BookmarkQueue.shared.enqueue(.create(itemId: itemId, time: 30, title: "after"))
        let provider = HookProvider()
        provider.deleteFails = APIError.http(400, "")
        await BookmarkQueue.shared.flush(provider: provider)
        #expect(BookmarkQueue.shared.pendingOps().isEmpty, "the refused delete is no longer sent, the create after it went")
        #expect(provider.created == [30], "the book is not held behind a refused bookmark")
        #expect(BookmarkQueue.shared.refusedOps() == [.delete(itemId: itemId, time: 5)], "nothing is thrown away: it stays on the device")
        #expect(history.entries.count == 1, "one line in the sync history: \(history.entries.count)")
        #expect(history.entries.first?.error != nil)
        await BookmarkQueue.shared.flush(provider: provider)
        #expect(history.entries.count == 1, "a refused bookmark is not sent again, so no second line")

        // A refusal that can pass keeps it queued, as before.
        for status in [401, 403, 408, 429, 503] {
            reset()
            provider.deleteFails = APIError.http(status, "")
            BookmarkQueue.shared.enqueue(.delete(itemId: itemId, time: 7))
            await BookmarkQueue.shared.flush(provider: provider)
            #expect(BookmarkQueue.shared.pendingOps() == [.delete(itemId: itemId, time: 7)], "\(status) can pass and stays queued")
            #expect(BookmarkQueue.shared.refusedOps().isEmpty)
        }
    }

    /// Every key of the queue, put back after a witness of a leftover.
    static let queueKeys = [AppStorageKeys.pendingBookmarkOps, AppStorageKeys.refusedBookmarkOps,
                            CorruptStore.asideKey(AppStorageKeys.pendingBookmarkOps),
                            AppStorageKeys.unreadableBookmarkOps, AppStorageKeys.rescuedBookmarkAside]

    @Test("a bookmark refused for good stays home, also over a queue an earlier run left aside in the app's store")
    func aRefusedBookmarkOverALeftoverAside() async throws {
        let leftover = try JSONEncoder().encode([BookmarkQueue.Operation.create(
            itemId: "leftover-\(UUID().uuidString)", time: 1, title: "leftover")])
        await Leftover.defaults([CorruptStore.asideKey(AppStorageKeys.pendingBookmarkOps): leftover],
                                keeping: Self.queueKeys) { await aBookmarkRefusedForGoodStaysHome() }
    }

    /// Each refusal is heard once, so Notices
    /// says it once per bookmark; a refused bookmark is not sent again.
    @Test("each bookmark refused for good is heard once, a second run hears none")
    func eachRefusalIsHeardOnce() async {
        reset()
        defer { reset() }
        let other = itemId + "-other"
        defer { BookmarkQueue.shared.cache([], forItemId: other) }
        let keptHistory = BookmarkQueue.shared.history
        BookmarkQueue.shared.history = RecordingHistory()
        defer { BookmarkQueue.shared.history = keptHistory }
        var heard: [[BookmarkQueue.Operation]] = []
        BookmarkQueue.shared.onRefused = { heard.append($0) }
        defer { BookmarkQueue.shared.onRefused = nil }
        BookmarkQueue.shared.enqueue(.delete(itemId: itemId, time: 5))
        BookmarkQueue.shared.enqueue(.delete(itemId: other, time: 9))
        let provider = HookProvider()
        provider.deleteFails = APIError.http(400, "")
        await BookmarkQueue.shared.flush(provider: provider)
        #expect(heard == [[.delete(itemId: itemId, time: 5), .delete(itemId: other, time: 9)]], "heard: \(heard)")
        await BookmarkQueue.shared.flush(provider: provider)
        #expect(heard.count == 1, "a refused bookmark was heard again")
    }

    @Test("the session lays the refused bookmarks into Notices", .needsTheSources)
    func theSessionSaysThemInNotices() throws {
        let wired = SourceTree.files(under: SourceTree.root.appendingPathComponent("Sources"))
            .filter { $0.pathExtension == "swift" }
            .filter { file in
                let text = (try? SourceTree.text(file)) ?? ""
                return text.contains(".onRefused = {") && text.contains(".bookmarksRefused(titles:")
            }
        #expect(wired.count == 1, "the refusals reach Notices in \(wired.count) places")
    }

    @Test("Created offline + deleted offline cancel each other out")
    func createThenDeleteCancelsOut() {
        reset()
        BookmarkQueue.shared.enqueue(.create(itemId: itemId, time: 42.4, title: "Test"))
        BookmarkQueue.shared.enqueue(.delete(itemId: itemId, time: 42.9))
        #expect(BookmarkQueue.shared.pendingOps().isEmpty)
    }

    @Test("A pending create appears optimistically in the effective list")
    func effectiveMergesPendingCreate() {
        reset()
        BookmarkQueue.shared.cache(
            [ABSBookmark(libraryItemId: itemId, title: "Server", time: 10, createdAt: nil)],
            forItemId: itemId
        )
        BookmarkQueue.shared.enqueue(.create(itemId: itemId, time: 20, title: "Offline"))
        let effective = BookmarkQueue.shared.effectiveBookmarks(forItemId: itemId)
        #expect(effective.map(\.title) == ["Server", "Offline"])
        reset()
    }

    @Test("A pending delete filters the cached server entry out")
    func effectiveFiltersPendingDelete() {
        reset()
        BookmarkQueue.shared.cache(
            [ABSBookmark(libraryItemId: itemId, title: "Server", time: 10, createdAt: nil)],
            forItemId: itemId
        )
        BookmarkQueue.shared.enqueue(.delete(itemId: itemId, time: 10))
        #expect(BookmarkQueue.shared.effectiveBookmarks(forItemId: itemId).isEmpty)
        // The delete stays as an op (no matching pending create).
        #expect(BookmarkQueue.shared.pendingOps().count == 1)
        reset()
    }

    @Test("The order of the ops is preserved")
    func preservesOrder() {
        reset()
        BookmarkQueue.shared.enqueue(.create(itemId: itemId, time: 1, title: "A"))
        BookmarkQueue.shared.enqueue(.create(itemId: itemId, time: 2, title: "B"))
        let ops = BookmarkQueue.shared.pendingOps()
        #expect(ops.count == 2)
        if case .create(_, let t, _, _) = ops[0] { #expect(t == 1) }
        if case .create(_, let t, _, _) = ops[1] { #expect(t == 2) }
        reset()
    }

    // MARK: - The flush and what arrives while it waits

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
            created.append(time)
        }
        /// The server's answer to a delete, thrown as the client throws it.
        var deleteFails: Error?
        func deleteBookmark(itemId: String, time: Double) async throws {
            if let deleteFails { throw deleteFails }
        }
    }

    @Test("a delete the server answers with 404 or 410 is done: the bookmark is gone there, and the book is not held")
    func aGoneBookmarkIsADoneDelete() async {
        for status in [404, 410] {
            reset()
            BookmarkQueue.shared.enqueue(.delete(itemId: itemId, time: 5))
            BookmarkQueue.shared.enqueue(.create(itemId: itemId, time: 30, title: "after"))
            let provider = HookProvider()
            provider.deleteFails = APIError.http(status, "")
            await BookmarkQueue.shared.flush(provider: provider)
            #expect(BookmarkQueue.shared.pendingOps().isEmpty, "\(status): the delete is done, the create after it went out")
            #expect(provider.created == [30], "\(status): the book is not held behind a bookmark that is gone")
        }
        reset()
        let provider = HookProvider()
        provider.deleteFails = APIError.http(500, "")
        BookmarkQueue.shared.enqueue(.delete(itemId: itemId, time: 5))
        await BookmarkQueue.shared.flush(provider: provider)
        #expect(BookmarkQueue.shared.pendingOps() == [.delete(itemId: itemId, time: 5)], "another failure keeps it, as before")
        reset()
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
        reset()
        defer { reset() }
        BookmarkQueue.shared.enqueue(.create(itemId: itemId, time: 10, title: "first"))
        let provider = HookProvider()
        let id = itemId
        provider.onCreate = { _ in
            BookmarkQueue.shared.enqueue(.create(itemId: id, time: 20, title: "during"))
        }
        await BookmarkQueue.shared.flush(provider: provider)
        #expect(provider.created == [10], "the precondition: the first one was sent while the second arrived")
        #expect(BookmarkQueue.shared.pendingOps() == [.create(itemId: itemId, time: 20, title: "during")])
    }

    @Test("a deletion during the sending of the same create reaches the server as a deletion")
    func aDeleteDuringTheSendBecomesADelete() async {
        reset()
        defer { reset() }
        BookmarkQueue.shared.enqueue(.create(itemId: itemId, time: 10, title: "first"))
        let provider = HookProvider()
        let id = itemId
        provider.onCreate = { time in
            BookmarkQueue.shared.enqueue(.delete(itemId: id, time: time))
        }
        await BookmarkQueue.shared.flush(provider: provider)
        #expect(provider.created == [10])
        #expect(BookmarkQueue.shared.pendingOps() == [.delete(itemId: itemId, time: 10)])
    }

    /// Runs `body` with the queue's server answered by `server`, and puts the
    /// answer back after.
    private func underServer(_ server: String?, _ body: () async -> Void) async {
        let kept = BookmarkQueue.shared.currentServer
        BookmarkQueue.shared.currentServer = { server }
        await body()
        BookmarkQueue.shared.currentServer = kept
    }

    @Test("a bookmark made under one server goes only to that server")
    func anOperationGoesOnlyToItsServer() async {
        reset()
        defer { reset() }
        let provider = HookProvider()
        await underServer("server-a") { BookmarkQueue.shared.enqueue(.create(itemId: itemId, time: 30, title: "a")) }
        await underServer("server-b") { await BookmarkQueue.shared.flush(provider: provider) }
        #expect(provider.created.isEmpty, "a bookmark of server A went to server B")
        await underServer("server-a") { await BookmarkQueue.shared.flush(provider: provider) }
        #expect(provider.created == [30], "back at its server the bookmark did not go")
    }

    @Test("a bookmark stored before bookmarks named their server belongs to the server it is first read under")
    func anOldOperationBelongsToTheFirstServer() async throws {
        reset()
        defer { reset() }
        // The stored form of a build before: no server in the operation.
        let old = Data(#"[{"create":{"itemId":"bookmark-test-item","time":40,"title":"old"}}]"#.utf8)
        UserDefaults.standard.set(old, forKey: AppStorageKeys.pendingBookmarkOps)
        let provider = HookProvider()
        await underServer("server-a") { _ = BookmarkQueue.shared.pendingOps() }
        await underServer("server-b") { await BookmarkQueue.shared.flush(provider: provider) }
        #expect(provider.created.isEmpty, "an old bookmark went to a server it was never read under")
        await underServer("server-a") { await BookmarkQueue.shared.flush(provider: provider) }
        #expect(provider.created == [40])
    }
}
}
#endif
