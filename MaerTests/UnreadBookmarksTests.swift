// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// Bookmarks of Subsonic that do not read, for a moment or for good: a
/// place kept here goes neither over one nobody saw nor waits for ever.
@MainActor
@Suite(.ownStores)
struct UnreadBookmarksTests {
    private static let album = "sub:album:al-1"
    nonisolated private static let songs = #"""
        "album": {"id": "al-1", "name": "Book", "song": [
          {"id": "s1", "title": "One", "duration": 100}, {"id": "s2", "title": "Two", "duration": 200}]}
        """#
    /// Another device's place: 50 seconds into the second song.
    nonisolated private static let elsewhere =
        #""bookmarks": {"bookmark": [{"position": 50000, "comment": "sub:album:al-1", "changed": "2026-09-07T18:20:39.067Z", "entry": {"id": "s2", "title": "x"}}]}"#

    private func stand(_ more: [String: String] = [:]) async throws -> SubsonicStand {
        try await SubsonicStand.start(["getAlbum": Self.songs, "getPlaylists": #""playlists": {}"#].merging(more) { $1 })
    }

    private func unread(_ provider: SubsonicProvider, later seconds: Int = 0) async throws -> Bool {
        provider.bookmarkClock = { ContinuousClock.now + .seconds(seconds) }
        return try await provider.fetchItemDetail(itemId: Self.album).progressIsUnread
    }

    @Test("one refusal, which can pass, is no answer; the place read next is the server's", arguments: [0, 70])
    func onePassingRefusal(code: Int) async throws {
        let stand = try await stand(["getBookmarks": Self.elsewhere])
        defer { stand.stop() }
        stand.refuse("getBookmarks", code: code)
        #expect(try await unread(stand.provider), "a passing fault decides that the server holds no place")
        await #expect(throws: (any Error).self, "the held place counts as written") {
            try await stand.provider.updateProgress(itemId: Self.album, currentTime: 30, duration: 300, isFinished: false)
        }
        stand.refuse("getBookmarks", false)
        #expect(try await stand.provider.fetchItemDetail(itemId: Self.album).userMediaProgress?.currentTime == 150)
        #expect(stand.asked("createBookmark").isEmpty)
    }

    @Test("a refused sign-in never says that the server has no bookmarks", arguments: [10, 40, 41, 43, 44])
    func aRefusedSignInIsNoAnswer(code: Int) async throws {
        let stand = try await stand()
        defer { stand.stop() }
        stand.refuse("getBookmarks", code: code)
        #expect(try await unread(stand.provider))
        #expect(try await unread(stand.provider, later: 60))
    }

    @Test("a server that refuses its bookmarks again after two seconds and never gave any has none, and nothing waits for it")
    func aServerWithoutBookmarks() async throws {
        let stand = try await stand()
        defer { stand.stop() }
        stand.refuse("getBookmarks", code: 0)
        #expect(try await unread(stand.provider))
        #expect(try await unread(stand.provider, later: 1), "the same moment asked twice")
        #expect(try await !unread(stand.provider, later: 3), "the title waits for good")
        try await stand.provider.updateProgress(itemId: Self.album, currentTime: 30, duration: 300, isFinished: false)
        _ = try await stand.provider.fetchAllProgress()
        #expect(await stand.provider.progressKnown(itemId: Self.album))
    }

    @Test("a server that gave this user bookmarks once has them, however often it fails, also after a restart of the app")
    func aServerThatGaveThem() async throws {
        let stand = try await stand(["getBookmarks": Self.elsewhere])
        defer { stand.stop() }
        #expect(try await !unread(stand.provider), "the precondition: they read once")
        stand.refuse("getBookmarks", code: 0)
        let client = try #require(SubsonicClient(serverURL: stand.server.url().absoluteString, username: "hoerer", password: "geheim-42"))
        let restarted = SubsonicProvider(client: client)
        #expect(try await unread(restarted))
        #expect(restarted.serverPlace(itemId: Self.album) == .unknown, "one refusal says that there is no place to lose")
        #expect(try await unread(restarted, later: 60), "a locked database reads as no bookmarks")
    }

    /// The general error above is forgotten at such a user as a fault of the
    /// moment; a clear refusal is kept, and one alone still says nothing.
    @Test("one clear refusal of a server that gave this user bookmarks does not say that nobody has a place there")
    func oneClearRefusalAfterBookmarks() async throws {
        let stand = try await stand(["getBookmarks": Self.elsewhere])
        defer { stand.stop() }
        #expect(try await !unread(stand.provider), "the precondition: they read once")
        stand.refuse("getBookmarks", code: 70)
        let client = try #require(SubsonicClient(serverURL: stand.server.url().absoluteString, username: "hoerer", password: "geheim-42"))
        let restarted = SubsonicProvider(client: client)
        #expect(try await unread(restarted))
        #expect(restarted.serverPlace(itemId: Self.album) == .unknown, "one refusal says that there is no place to lose")
    }

    @Test("bookmarks unread at the open and read at the write: a place of another device in them is compared first, one of this device or none is not")
    func theHeldWriteCompares() async throws {
        for (own, answer) in [(false, Self.elsewhere), (true, Self.elsewhere), (false, #""bookmarks": {}"#)] {
            let stand = try await stand(["getBookmarks": answer])
            defer { stand.stop() }
            ListeningStore.clearBackup(Self.album)
            if own { ListeningStore.noteFlushed(Self.album, position: 150, atMs: 1_000, epoch: nil) }
            stand.block("getBookmarks")
            #expect(try await unread(stand.provider))
            stand.block("getBookmarks", false)
            guard answer == Self.elsewhere, !own else {
                try await stand.provider.updateProgress(itemId: Self.album, currentTime: 160, duration: 300, isFinished: false)
                #expect(stand.asked("createBookmark").count == 1, "own=\(own)")
                continue
            }
            await #expect(throws: (any Error).self) {
                try await stand.provider.updateProgress(itemId: Self.album, currentTime: 30, duration: 300, isFinished: false)
            }
            #expect(stand.asked("createBookmark").isEmpty, "a place nobody compared was written over")
            // The queue asks for all of them and compares.
            _ = try await stand.provider.fetchAllProgress()
            try await stand.provider.updateProgress(itemId: Self.album, currentTime: 160, duration: 300, isFinished: false)
            #expect(stand.asked("createBookmark").count == 1, "the place is held for good")
        }
    }

    private final class Rows: SyncQueueStorage {
        var held: [String: SyncQueue.PendingUpdate] = [:]
        func load() -> [String: SyncQueue.PendingUpdate] { held }
        func save(_ pending: [String: SyncQueue.PendingUpdate]) { held = pending }
        func awaitPendingWrites() async {}
        let startReadFailed = false
    }

    @Test("right after the start of the app the queue sends no place while the bookmarks do not read")
    func theQueueWaitsForTheBookmarks() async throws {
        let stand = try await stand(["getBookmarks": Self.elsewhere])
        defer { stand.stop() }
        stand.block("getBookmarks")
        let rows = Rows()
        let queue = SyncQueue(storage: rows, defaults: AppStorageKeys.store)
        await queue.enqueue(itemId: Self.album, currentTime: 160, duration: 300, isFinished: false)
        await queue.flush { _ in ProgressTarget(key: "source", client: stand.provider) }
        #expect(stand.asked("createBookmark").isEmpty, "a place went over one nobody read")
        #expect(await !stand.provider.progressKnown(itemId: Self.album), "the places of this device count as the server's")
        #expect(rows.held[Self.album]?.currentTime == 160, "the place is gone")
        stand.block("getBookmarks", false)
        await queue.flush { _ in ProgressTarget(key: "source", client: stand.provider) }
        #expect(stand.asked("createBookmark").map { $0.query("position") } == ["60000"])
        #expect(rows.held[Self.album] == nil)
    }

    @Test("a title with a bookmark whose songs do not read holds its place back, another one does not wait for it")
    func theSongsDoNotRead() async throws {
        let stand = try await stand(["getBookmarks": Self.elsewhere])
        defer { stand.stop() }
        stand.block("getAlbum")
        _ = try await stand.provider.fetchAllProgress()
        #expect(await !stand.provider.progressKnown(itemId: Self.album), "a place of another device counts as none")
        #expect(await stand.provider.progressKnown(itemId: "sub:album:al-2"))
        stand.block("getAlbum", false)
        #expect(try await stand.provider.fetchAllProgress()[Self.album]?.currentTime == 150)
        #expect(await stand.provider.progressKnown(itemId: Self.album), "the place is held for good")
    }

    /// The bookmarks of the pass do not read; while it waits for the
    /// playlists they come back, and the page of the album reads them.
    @Test("a read of an album beside the queue's own question does not answer for it")
    func anotherReadIsNoAnswerForTheQueue() async throws {
        let stand = try await stand()
        defer { stand.stop() }
        let bookmarksRead = Mutex(false), gate = DispatchSemaphore(value: 0)
        stand.server.reply { request in
            func ok(_ inner: String) -> LoopbackServer.Reply {
                .answer(.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1", \#(inner)}}"#))
            }
            switch SubsonicStand.endpoint(request) {
            case "getAlbum": return ok(Self.songs)
            case "getBookmarks": return bookmarksRead.withLock { $0 } ? ok(Self.elsewhere) : .answer(.status(503))
            case "getPlaylists":
                gate.wait()
                gate.signal()
                return ok(#""playlists": {}"#)
            default: return ok(#""none": {}"#)
            }
        }
        let rows = Rows()
        let queue = SyncQueue(storage: rows, defaults: AppStorageKeys.store)
        await queue.enqueue(itemId: Self.album, currentTime: 30, duration: 300, isFinished: false)
        // This device's own place, which the pass gets in place of the server's.
        ListeningStore.record(Self.album, position: 30, duration: 300, atMs: 1_000)
        let pass = Task { await queue.flush { _ in ProgressTarget(key: "source", client: stand.provider) } }
        await eventually("the pass waits for the playlists") { !stand.asked("getPlaylists").isEmpty }
        bookmarksRead.withLock { $0 = true }
        let opened = try? await stand.provider.fetchItemDetail(itemId: Self.album)
        gate.signal()
        await pass.value
        #expect(opened?.userMediaProgress?.currentTime == 150, "the precondition: the page read the other device's place")
        #expect(stand.asked("createBookmark").isEmpty, "the queue went over a place it did not compare")
        #expect(rows.held[Self.album]?.currentTime == 30, "the place is gone")
        await queue.flush { _ in ProgressTarget(key: "source", client: stand.provider) }
        #expect(await stand.provider.progressKnown(itemId: Self.album), "the next pass does not compare it")
    }
}
#endif
