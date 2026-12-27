// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A switch of the Audiobookshelf server loses no stand heard offline: a
/// stand queued under the old server waits for it instead of being sent to
/// the new one and dropped on its absence answer.
@MainActor
@Suite(.serialized, .ownStores)
struct ABSServerSwitchTests {
    /// One server with one book library; refuses a title it does not hold
    /// with 404, as Audiobookshelf answers it.
    final class Server: AudioProvider {
        let books: [Maer.LibraryItem]
        let progress: [String: BookProgress]
        var sent: [String: Double] = [:]
        init(books: [String], progress: [String: BookProgress] = [:]) {
            self.books = books.map(Self.book)
            self.progress = progress
        }
        static func book(_ id: String) -> Maer.LibraryItem {
            Maer.LibraryItem(id: id, media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: id, authorName: nil, narratorName: nil,
                                              seriesName: nil, genres: nil, publishedYear: nil, description: nil),
                duration: 1000, chapters: nil, tracks: nil), addedAt: nil)
        }
        var providerId: String { "abs-switch" }
        var keepsMarksOnDevice: Bool { false }
        var capabilities: ProviderCapabilities { [.progressSync] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [ABSLibrary(id: "books", name: "Books", mediaType: "book")] }
        func fetchLibraryItems(libraryId: String) async throws -> [Maer.LibraryItem] { books }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw NSError(domain: "abs-switch", code: 404) }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { progress }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            guard books.contains(where: { $0.id == itemId }) else { throw APIError.http(404, "Not Found") }
            sent[itemId] = currentTime
        }
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// The register of owners, a file beside the database and outside the
    /// stores of a case, put back after it.
    struct Saved {
        let owners = ItemOwnerShelf.app.flatMap { try? Data(contentsOf: $0.file) }
        func restore() {
            guard let file = ItemOwnerShelf.app?.file else { return }
            if let owners { try? owners.write(to: file, options: .atomic) } else { try? FileManager.default.removeItem(at: file) }
        }
    }

    private func queue() throws -> (SyncQueue, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("abs-switch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let database = MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path)
        return (SyncQueue(storage: SyncQueueRowStorage(database: database)), directory)
    }

    @Test("the rule: a state goes to its own server, a foreign one waits")
    func theRule() {
        let now = ABSServerScope.QueueServers(library: "https://b", jellyfin: "https://jelly-b", subsonic: "https://sub-b")
        let fate = { (id: String, server: String?, queued: Double?, switched: Double?) in
            ABSServerScope.queueFate(itemId: id, entryServer: server, queuedAt: queued, current: now, switchedAt: switched)
        }
        #expect(fate("book", "https://b", 10, 5) == .send)
        #expect(fate("book", "https://a", 10, 5) == .wait)
        #expect(fate("book", nil, 1, 5) == .sendKeptOnAbsence, "an older entry from before the switch")
        #expect(fate("book", nil, 10, 5) == .send)
        #expect(fate("book", nil, 10, nil) == .send)
        // A title of a music server waits under another address of its
        // family, not under another family's.
        #expect(fate("jf:book:1", "https://jelly-a", 10, 5) == .wait)
        #expect(fate("jf:book:1", "https://jelly-b", 10, 5) == .send)
        #expect(fate("sub:album:1", "https://sub-a", 10, 5) == .wait)
        #expect(fate("sub:album:1", "https://sub-b", 10, 5) == .send)
        #expect(fate("sub:album:1", "https://jelly-b", 10, 5) == .wait, "the other family's server is not its own")
        #expect(fate("sub:album:1", nil, 1, 5) == .send, "an entry from before the stamp goes, as before")
        #expect(fate("rss:feed:ep", nil, 1, 5) == .send)
        #expect(ABSServerScope.server(of: "book", in: now) == "https://b")
        #expect(ABSServerScope.server(of: "jf:book:1", in: now) == "https://jelly-b")
        #expect(ABSServerScope.server(of: "sub:album:1", in: now) == "https://sub-b")
        #expect(ABSServerScope.server(of: "rss:feed:ep", in: now) == nil)
        #expect(ABSServerScope.server(of: "jf:book:1", in: .init(library: "https://b")) == nil,
                "no Jellyfin server stored, no stamp")
    }

    /// The queue stamps a title of Jellyfin or Subsonic with the address of
    /// its server now, so the rule above can hold it after a switch.
    @Test("the queue stamps a title from Jellyfin and Subsonic with the address of its server")
    @MainActor
    func theQueueStampsMusicServers() async {
        AppStorageKeys.jellyfinServerURLValue = "https://Jelly-A.example/"
        AppStorageKeys.subsonicServerURLValue = ""
        let storage = MemoryQueue()
        let queue = SyncQueue(storage: storage)
        await queue.enqueue(itemId: "jf:book:1", currentTime: 600, duration: 600, isFinished: true)
        await queue.enqueue(itemId: "sub:album:1", currentTime: 600, duration: 600, isFinished: true)
        #expect(storage.entries["jf:book:1"]?.server == "https://jelly-a.example", "the mark carries its server")
        #expect(storage.entries["sub:album:1"]?.server == nil, "no Subsonic server stored, no stamp")
    }

    /// A source's page counts what that source can send now: its own titles,
    /// without a mark waiting for another server of its family.
    @Test("the count of waiting states of a source counts only what it can send now")
    @MainActor
    func aSourceCountsWhatItCanSend() async {
        AppStorageKeys.set("https://abs.example", for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.jellyfinServerURLValue = "https://jelly-a.example"
        let storage = MemoryQueue()
        let queue = SyncQueue(storage: storage)
        await queue.enqueue(itemId: "book-sr", currentTime: 10, duration: 600, isFinished: false)
        await queue.enqueue(itemId: "jf:book:sr", currentTime: 600, duration: 600, isFinished: true)
        #expect(queue.sendableCount(where: ItemNamespace.isAudiobookshelf) == 1, "the Audiobookshelf page counts its own")
        #expect(queue.sendableCount(where: { ItemNamespace.serverFamily(of: $0) == .jellyfin }) == 1)
        AppStorageKeys.jellyfinServerURLValue = "https://jelly-b.example"
        #expect(queue.sendableCount(where: { ItemNamespace.serverFamily(of: $0) == .jellyfin }) == 0,
                "a mark waiting for its former server is nothing to send")
        #expect(queue.sendableCount(where: ItemNamespace.isAudiobookshelf) == 1)
        #expect(queue.allPending().count == 2, "the waiting mark stays queued")
        AppStorageKeys.jellyfinServerURLValue = "https://jelly-a.example"
        #expect(queue.sendableCount(where: { ItemNamespace.serverFamily(of: $0) == .jellyfin }) == 1, "back on its server it counts again")
    }

    @Test("a queue entry from the time before the server reads without a server")
    func anOlderEntryReadsWithoutAServer() throws {
        let old = Data(#"{"currentTime":321,"duration":1000,"isFinished":false,"queuedAt":5}"#.utf8)
        let entry = try JSONDecoder().decode(SyncQueue.PendingUpdate.self, from: old)
        #expect(entry.server == nil && entry.currentTime == 321 && entry.queuedAt == 5)
    }

    @Test("Switch from A to B and back: the state of A played offline stays and goes to A, never to B")
    func aSwitchKeepsTheUnsentStand() async throws {
        let saved = Saved()
        defer { saved.restore() }
        let (queue, directory) = try queue()
        defer { try? FileManager.default.removeItem(at: directory) }
        let bookA = "switch-a-\(UUID().uuidString)"
        let bookB = "switch-b-\(UUID().uuidString)"
        let now = Date().timeIntervalSince1970 * 1000

        // Signed in at A, A fully loaded once; offline heard to 321 s, sent 100 s.
        AppStorageKeys.noteABSSignIn("https://a.example", nowMs: now - 120_000)
        ListeningStore.noteFlushed(bookA, position: 100, atMs: now - 60_000)
        ListeningStore.store(bookA, entry: [321, now])
        await queue.enqueue(itemId: bookA, currentTime: 321, duration: 1000, isFinished: false)
        #expect(queue.pendingUpdate(itemId: bookA)?.server == "https://a.example", "the stand carries its server")

        // The switch, and B's first full load.
        AppStorageKeys.noteABSSignIn("https://b.example", nowMs: now + 1)
        AppStorageKeys.set(nil, for: AppStorageKeys.selectedLibraryId)
        let serverB = Server(books: [bookB])
        await LibraryViewModel(provider: serverB, database: OwnDatabase.make()).loadLibrary()
        #expect(ListeningStore.backup(bookA)?.first == 321, "B's first load cleaned A's stand")

        // The queue sends while B is signed in.
        await queue.flush { _ in ProgressTarget(key: "abs", client: serverB) }
        #expect(serverB.sent[bookA] == nil, "A's stand went to B")
        #expect(queue.pendingUpdate(itemId: bookA)?.currentTime == 321, "A's stand left the queue under B")

        // Back to A: the stand goes there.
        AppStorageKeys.noteABSSignIn("https://a.example", nowMs: now + 2)
        let serverA = Server(books: [bookA], progress: [bookA: BookProgress(fraction: 0.1, isFinished: false,
                                                                            lastUpdate: now - 60_000, currentTime: 100)])
        await queue.flush { _ in ProgressTarget(key: "abs", client: serverA) }
        #expect(serverA.sent[bookA] == 321, "the unsent stand did not reach its server")
        #expect(!queue.hasPendingUpdate(itemId: bookA))
    }

    @Test("a server has a name: without credentials, host lowercase, without default port and slash")
    func aServerHasOneName() {
        let name = "https://abs.example.com"
        #expect(ABSServerScope.identity(of: "https://Name:Secret@ABS.Example.com:443/") == name)
        #expect(ABSServerScope.identity(of: "HTTPS://abs.example.com/?token=abc#x") == name)
        #expect(ABSServerScope.identity(of: "http://abs.example.com:80") == "http://abs.example.com")
        #expect(ABSServerScope.identity(of: "https://abs.example.com:13378/sub/") == "https://abs.example.com:13378/sub",
                "another port and a path are part of the server")
        #expect(ABSServerScope.identity(of: "https://other.example.com") != name)
    }

    @Test("the sign-in remembers the name without credentials, another spelling is the same server")
    func theSignInKeepsNoSecret() {
        AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.noteABSSignIn("https://Name:Secret@ABS.Example.com/", nowMs: 1)
        let stored = AppStorageKeys.string(AppStorageKeys.absSignedInServer)
        #expect(stored == "https://abs.example.com", "the settings hold \(stored ?? "nothing")")
        #expect(stored?.contains("Secret") == false)
        AppStorageKeys.noteABSSignIn("https://abs.example.com:443", nowMs: 2)
        #expect(AppStorageKeys.double(AppStorageKeys.absServerSwitchedAt) == 1, "another spelling counted as a switch")
        #expect(ABSServerScope.server(of: "book", in: .init(library: "https://Name:Secret@abs.example.com")) == "https://abs.example.com",
                "a queued stand carries the name")
    }

    /// A queue whose entries the witness writes in their old form.
    private final class MemoryQueue: SyncQueueStorage {
        var entries: [String: SyncQueue.PendingUpdate] = [:]
        func load() -> [String: SyncQueue.PendingUpdate] { entries }
        func save(_ pending: [String: SyncQueue.PendingUpdate]) { entries = pending }
        func awaitPendingWrites() async {}
        let startReadFailed = false
    }

    @Test("remembered servers from before the name move once: settings and queue without credentials")
    func olderServersMoveToTheirName() async {
        AppStorageKeys.set("https://Name:Secret@ABS.Example.com/", for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.normalizeABSServers()
        #expect(AppStorageKeys.string(AppStorageKeys.absSignedInServer) == "https://abs.example.com")

        let storage = MemoryQueue()
        storage.entries["book"] = SyncQueue.PendingUpdate(currentTime: 321, duration: 1000, isFinished: false,
                                                           queuedAt: 5, server: "https://Name:Secret@ABS.Example.com/")
        let queue = SyncQueue(storage: storage)
        #expect(await queue.normalizeServers() == 1)
        #expect(storage.entries["book"]?.server == "https://abs.example.com", "the queue keeps the secret")
        #expect(storage.entries["book"]?.currentTime == 321, "the stand itself moved")
        // The old raw value and the name are one server for the rule.
        #expect(ABSServerScope.queueFate(itemId: "book", entryServer: "https://Name:Secret@ABS.Example.com/",
                                         queuedAt: 5, current: .init(library: "https://abs.example.com"), switchedAt: 1) == .send)
    }

    @Test("an entry from before the switch without a server goes to the new server, whose 404 does not discard it")
    func anOlderEntryIsKeptOnAbsenceAfterASwitch() async throws {
        let saved = Saved()
        defer { saved.restore() }
        let (queue, directory) = try queue()
        defer { try? FileManager.default.removeItem(at: directory) }
        let book = "switch-old-\(UUID().uuidString)"
        let now = Date().timeIntervalSince1970 * 1000
        // An entry from before the rule: no server signed in, none stamped.
        AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInServer)
        await queue.enqueue(itemId: book, currentTime: 77, duration: 1000, isFinished: false)
        #expect(queue.pendingUpdate(itemId: book)?.server == nil, "the precondition: an entry without a server")
        AppStorageKeys.noteABSSignIn("https://b.example", nowMs: now + 60_000)
        let serverB = Server(books: [])
        await queue.flush { _ in ProgressTarget(key: "abs", client: serverB) }
        #expect(queue.pendingUpdate(itemId: book)?.currentTime == 77, "the absence answer after a switch dropped the stand")
    }

    @Test("an entry without a server whose book belongs to server A waits under B, even if B knows the book")
    func anOlderEntryOfAnOwnedBookWaits() async throws {
        let saved = Saved()
        defer { saved.restore() }
        let (queue, directory) = try queue()
        defer { try? FileManager.default.removeItem(at: directory) }
        let book = "switch-owned-\(UUID().uuidString)"
        let now = Date().timeIntervalSince1970 * 1000
        AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInServer)
        await queue.enqueue(itemId: book, currentTime: 77, duration: 1000, isFinished: false)
        #expect(queue.pendingUpdate(itemId: book)?.server == nil, "the precondition: an entry without a server")
        var owners = ItemOwnerShelf.app?.read().value ?? ItemOwners()
        owners.noteFullLoad(ids: [book], server: "https://a.example")
        ItemOwnerShelf.app?.write(owners, afterCorruptRead: false)
        AppStorageKeys.noteABSSignIn("https://b.example", nowMs: now)
        let serverB = Server(books: [book])
        await queue.flush { _ in ProgressTarget(key: "abs", client: serverB) }
        #expect(serverB.sent[book] == nil, "a stand of A's book went to B")
        #expect(queue.pendingUpdate(itemId: book)?.currentTime == 77, "the stand of A's book left the queue under B")
    }
}
#endif
