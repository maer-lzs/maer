// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A book missing from the server's list is no book that is gone: the person
/// may see fewer books, or the server lists them again tomorrow. What a
/// person made with it stays on the device, however whole the list is.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct BooksMissingFromTheListTests {
    typealias Server = ABSServerSwitchTests.Server

    /// One full load of `books`, and the end of what it set off.
    private func load(_ books: [String], database: MaerDatabase) async {
        let model = LibraryViewModel(provider: Server(books: books), database: database)
        await model.loadLibrary()
        // may be nil: a load that cleans nothing sets nothing off.
        await model.keySweep?.value
    }

    @Test("a whole list that names only some of the books, or none, takes nothing of the others: place, speed, end heard, jumps, bookmarks and the mark heard stay",
          arguments: [false, true], [1, 0])
    func aShorterListTakesNothing(knewTwoServers: Bool, named: Int) async throws {
        let saved = ABSServerSwitchTests.Saved()
        defer { saved.restore() }
        if knewTwoServers { AppStorageKeys.noteABSSignIn("https://other.example", nowMs: 1) }
        AppStorageKeys.noteABSSignIn("https://one.example", nowMs: 2)
        let database = OwnDatabase.make()
        let tag = UUID().uuidString
        let (listed, unseen, heard) = ("fewer-listed-\(tag)", "fewer-unseen-\(tag)", "fewer-heard-\(tag)")
        await load([listed, unseen, heard], database: database)

        let d = AppStorageKeys.store
        let now = Date().timeIntervalSince1970 * 1000
        ListeningStore.store(unseen, entry: [321, now, 1000])
        ListeningStore.store(heard, entry: [1000, now, 1000])
        d.set(1.5, forKey: AppStorageKeys.playbackRate(unseen))
        d.set([1.0], forKey: PlayedTail.key(unseen))
        JumpRingRows.matching(d).setEntry(CarrierRowsSpec.entryOwner, unseen, [[1, 2, 3, 4, 5, 6]])
        BookmarkCacheRows.matching(d).setEntry(CarrierRowsSpec.entryOwner, unseen,
                                               [ABSBookmark(libraryItemId: unseen, title: "Mark", time: 60, createdAt: 1)])

        // The same server, the same one library: the person sees fewer books.
        for _ in 1...2 { await load(named == 0 ? [] : [listed], database: database) }

        #expect(ListeningStore.backup(unseen)?.first == 321, "the place is gone")
        #expect(ListeningStore.backup(heard)?.first == 1000, "the mark heard is gone")
        #expect(d.object(forKey: AppStorageKeys.playbackRate(unseen)) as? Double == 1.5, "the speed is gone")
        #expect(d.object(forKey: PlayedTail.key(unseen)) != nil, "the end heard is gone")
        #expect(JumpRingRows.matching(d).entry(CarrierRowsSpec.entryOwner, unseen) != nil, "the jumps are gone")
        #expect(BookmarkCacheRows.matching(d).entry(CarrierRowsSpec.entryOwner, unseen) != nil, "the bookmarks are gone")
        #expect(ItemOwnerShelf.app?.read().value?.owner(of: unseen) == "https://one.example",
                "nobody knows any more whose book it is")
    }

    /// One course: heard on while the server has no such book any more, its
    /// answer to the place, a whole list without the book, the next start.
    /// Nothing sounds: the title is really loaded, its engine is not needed.
    @Test("a downloaded book the server no longer lists begins where it was heard last, after every load", .heldTrack)
    func aDownloadGoesOnWithoutItsServer() async throws {
        let saved = ABSServerSwitchTests.Saved()
        defer { saved.restore() }
        AppStorageKeys.noteABSSignIn("https://one.example", nowMs: 1)
        let database = OwnDatabase.make()
        let tag = UUID().uuidString
        let (book, other) = ("li_download-\(tag)", "li_other-\(tag)")
        await load([book, other], database: database)
        // The server took 20; then the book left it and was heard on to 41.
        ListeningStore.noteFlushed(book, position: 20, atMs: RestoreAsksFirstTests.ago(30), epoch: nil)
        ListeningStore.record(book, position: 41, duration: 60, atMs: RestoreAsksFirstTests.ago(5))
        let queue = SyncQueue(storage: SyncQueueSwitchTests.Storage(), defaults: AppStorageKeys.store)
        await queue.enqueue(itemId: book, currentTime: 41, duration: 60, isFinished: false)
        let server = Server(books: [other])
        await queue.flush { _ in ProgressTarget(key: "main", client: server) }
        try #require(!queue.hasPendingUpdate(itemId: book), "the precondition: the server's 404 took the place out of the queue")

        let kept = RestoreAsksFirstTests.Server(file: try HeldTrack.address(), id: book, position: 0, minutesAgo: 600)
        kept.offline = true
        for round in 1...2 {
            await load([other], database: database)
            let model = PlayerViewModel(provider: kept, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            defer { if !model.isStopped { model.stop() } }
            await model.load(item: kept.kept, isOfflineFallback: true, detailIsKept: true)
            model.player = nil
            #expect(model.currentTime == 41, "load \(round): the download begins at \(model.currentTime)")
        }
    }
}
#endif
