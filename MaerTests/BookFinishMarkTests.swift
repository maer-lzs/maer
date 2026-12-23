// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// "Mark as finished" for a book goes through one door, from the detail page
/// and from the tile menu alike; a catalogue title's mark lands on the device.
@MainActor
@Suite(.ownStores)
struct BookFinishMarkTests {
    @Test("the gesture goes to its place per title: catalog locally, server fully, offline into the queue, an error writes nothing")
    func eachTitleGoesToItsPlace() {
        #expect(BookFinishMark.step(keptHere: true, target: true, fetch: .failed, knownDuration: 600, knownFraction: 0.2)
                == .local(position: 600, duration: 600), "a catalogue title is marked on the device, whatever the server said")
        #expect(BookFinishMark.step(keptHere: true, target: true, fetch: .failed, knownDuration: 0, knownFraction: 0)
                == .local(position: 1, duration: 0), "a finished mark without a known length still stands past the start")
        #expect(BookFinishMark.step(keptHere: true, target: false, fetch: .failed, knownDuration: 600, knownFraction: 1)
                == .local(position: 0, duration: 600))
        #expect(BookFinishMark.step(keptHere: false, target: true, fetch: .fresh(duration: 900, currentTime: 300),
                                    knownDuration: 800, knownFraction: 0.5)
                == .send(currentTime: 900, duration: 900), "the server's own numbers lead, the whole record goes")
        #expect(BookFinishMark.step(keptHere: false, target: false, fetch: .fresh(duration: 900, currentTime: 300),
                                    knownDuration: 800, knownFraction: 0.5)
                == .send(currentTime: 300, duration: 900), "unmarking keeps the real position")
        #expect(BookFinishMark.step(keptHere: false, target: false, fetch: .offline, knownDuration: 800, knownFraction: 0.5)
                == .queue(currentTime: 400, duration: 800), "offline the decision is queued with the known values")
        #expect(BookFinishMark.step(keptHere: false, target: true, fetch: .failed, knownDuration: 800, knownFraction: 0.5)
                == .refuse)
    }

    /// The door with a queue, an Up Next and a listening history of its own.
    private struct Door {
        let sync: SyncQueue
        let upNext = PlayQueue(isPlayable: { _ in true })
        let history: ListenHistory

        init() {
            let database = OwnDatabase.make()
            sync = SyncQueue(storage: SyncQueueRowStorage(database: database))
            history = ListenHistory(database: database, identity: { nil })
        }

        func mark(_ entry: LibraryEntry, progress: BookProgress? = nil, by provider: any AudioProvider,
                  library: LibraryViewModel? = nil) async -> BookFinishMark.Outcome {
            await BookFinishMark.apply(entry, target: true, progress: progress, provider: provider,
                                       coordinator: CoordinatorRig.make(provider: provider), libraryViewModel: library,
                                       history: history, sync: sync, upNext: upNext)
        }
    }

    @Test("marked as played, the listening state of a catalog title is on the device, from every surface")
    func aCatalogueMarkLandsOnTheDevice() async {
        let id = FreeCatalog.librivoxPrefix + "finish"
        let entry = LibraryEntry(item: LibraryItem(id: id, media: nil, addedAt: nil), progress: nil)
        let progress = BookProgress(fraction: 0.5, isFinished: false, lastUpdate: 0, currentTime: 600)
        let outcome = await Door().mark(entry, progress: progress, by: FreeCatalogProvider.shared)
        #expect(outcome.step == .local(position: 600, duration: 600))
        #expect(outcome.reason == nil)
        #expect(ListeningStore.mark(id)?.position == 600, "the mark went where the catalogue writes nothing")
    }

    @Test("after a queued mark the list shows it at once, without network and without further occasion")
    func theListShowsAQueuedMarkAtOnce() async {
        let id = "finish-witness-\(UUID().uuidString)"
        let provider = MockProvider()
        provider.failDetailOffline = true
        let library = LibraryViewModel(provider: provider, database: OwnDatabase.make())
        let item = LibraryItem(id: id, media: LibraryItemMedia(
            metadata: LibraryItemMetadata(title: id, authorName: nil, narratorName: nil,
                                          seriesName: nil, genres: nil, publishedYear: nil, description: nil),
            duration: 100, chapters: nil, tracks: nil), addedAt: nil)
        let started = BookProgress(fraction: 0.5, isFinished: false,
                                   lastUpdate: Date().timeIntervalSince1970 * 1000, currentTime: 50)
        library._seedForUITest([LibraryEntry(item: item, progress: started)])
        #expect(library.continueAll.contains { $0.id == id }, "the started book is not in the list, the case measures nothing")
        let door = Door()
        let outcome = await door.mark(LibraryEntry(item: item, progress: started), progress: started, by: provider, library: library)
        #expect(outcome.step == .queue(currentTime: 100, duration: 100), "offline the mark is queued")
        #expect(door.sync.pendingUpdate(itemId: id)?.isFinished == true, "the queue does not hold the mark")
        #expect(!library.continueAll.contains { $0.id == id }, "the finished book still stands in the list")
    }

    /// A server title's source: it answers with fresh numbers and writes,
    /// or refuses the write with `writeError`. Counts the writes and keeps
    /// the last flag. It carries no capability at all, like Jellyfin and
    /// Subsonic: whether a mark is sent is the source's own answer.
    private final class AnsweringProvider: AudioProvider {
        let keepsMarksOnDevice: Bool
        var writeError: Error?
        var writes = 0
        var lastFinished: Bool?
        init(keepsMarksOnDevice: Bool = false, writeError: Error? = nil) {
            self.keepsMarksOnDevice = keepsMarksOnDevice
            self.writeError = writeError
        }
        var providerId: String { "answering" }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            LibraryItemDetail(id: itemId, media: BookFinishMarkTests.media(itemId),
                              userMediaProgress: MediaProgress(currentTime: 300, duration: 900, progress: nil,
                                                               isFinished: false, lastUpdate: nil))
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            writes += 1
            lastFinished = isFinished
            if let writeError { throw writeError }
        }
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    nonisolated static func media(_ id: String) -> LibraryItemMedia {
        LibraryItemMedia(metadata: LibraryItemMetadata(title: id, authorName: nil, narratorName: nil, seriesName: nil,
                                                       genres: nil, publishedYear: nil, description: nil),
                         duration: 900, chapters: nil, tracks: nil)
    }

    private func book(_ prefix: String) -> LibraryEntry {
        let id = "\(prefix)-\(UUID().uuidString)"
        return LibraryEntry(item: LibraryItem(id: id, media: Self.media(id), addedAt: nil), progress: nil)
    }

    @Test("a sent mark is a refusal with a sentence on 403, 404 and 410; the queue drops only 404 and 410")
    func theRefusalRules() {
        #expect(SyncRules.refusesTheMark(status: 403))
        #expect(SyncRules.refusesTheMark(status: 404))
        #expect(SyncRules.refusesTheMark(status: 410))
        #expect(!SyncRules.refusesTheMark(status: 401), "the access, not the content: queued for after the sign-in")
        #expect(!SyncRules.refusesTheMark(status: 429))
        #expect(!SyncRules.refusesTheMark(status: 503))
        #expect(SyncRules.queueDrops(status: 404))
        #expect(SyncRules.queueDrops(status: 410))
        #expect(!SyncRules.queueDrops(status: 403), "a 403 can come from in front of the server and says nothing about the title")
        #expect(!SyncRules.queueDrops(status: 401))
        #expect(!SyncRules.queueDrops(status: 503))
        #expect(SyncQueue.httpStatus(of: APIError.http(403, "")) == 403)
        #expect(SyncQueue.httpStatus(of: JellyfinClient.JellyfinError.http(404)) == 404)
        #expect(SyncQueue.httpStatus(of: SubsonicClient.SubsonicError.http(410)) == 410)
        #expect(SyncQueue.httpStatus(of: URLError(.notConnectedToInternet)) == nil)
    }

    @Test("every source says itself whether a mark reaches it: servers send, local files, catalogs, feeds and radio keep it")
    func everySourceAnswersWhereItsMarkGoes() {
        let session = AppSession.shared
        let answers: [(id: String, keeps: Bool)] = [
            ("abs-book-id", false), ("jf:book:x", false), ("sub:album:x", false),
            ("local:x", true), (FreeCatalog.librivoxPrefix + "x", true), ("rss:x", true), ("radio:x", true),
        ]
        for answer in answers {
            #expect(session.provider(for: answer.id).keepsMarksOnDevice == answer.keeps, "\(answer.id)")
        }
    }

    @Test("a book of a source without Audiobookshelf sync (Jellyfin, Booksonic) gets its mark sent")
    func aMarkReachesASourceWithoutTheReconcile() async {
        let entry = book("jf:book")
        let provider = AnsweringProvider()
        let outcome = await Door().mark(entry, by: provider)
        #expect(outcome.step == .send(currentTime: 900, duration: 900), "the mark stayed on the device")
        #expect(provider.writes == 1)
        #expect(provider.lastFinished == true)
    }

    @Test("if the server refuses the write on its merits, everything stays: nothing queued, Up Next unchanged, the sentence appears")
    func aRefusedWriteChangesNothing() async {
        let entry = book("refused")
        let door = Door()
        door.upNext.playLast(entry.id)
        let provider = AnsweringProvider(writeError: APIError.http(403, "forbidden"))
        let outcome = await door.mark(entry, by: provider)
        #expect(provider.writes == 1, "the precondition: the write was tried")
        #expect(outcome.step == .refuse)
        #expect(outcome.reason != nil, "the person hears nothing")
        #expect(!door.sync.hasPendingUpdate(itemId: entry.id), "a refused mark waits in the queue to be sent again")
        #expect(door.upNext.contains(entry.id), "a refused mark took the title out of Up Next")
    }

    @Test("a temporary error on the write queues the mark and takes the title out of Up Next")
    func aPassingFailureQueuesTheMark() async {
        let entry = book("passing")
        let door = Door()
        door.upNext.playLast(entry.id)
        #expect(door.upNext.contains(entry.id), "the precondition: the title waits in Up Next")
        let provider = AnsweringProvider(writeError: APIError.http(503, "busy"))
        let outcome = await door.mark(entry, by: provider)
        #expect(outcome.step == .send(currentTime: 900, duration: 900))
        #expect(door.sync.pendingUpdate(itemId: entry.id)?.isFinished == true, "the mark is lost instead of queued")
        #expect(!door.upNext.contains(entry.id))
    }

    @Test("a local file carries its mark on the device, its source writes nothing")
    func aLocalFileKeepsItsMarkHere() async {
        let entry = book("local:finish")
        let provider = AnsweringProvider(keepsMarksOnDevice: true)
        let outcome = await Door().mark(entry, by: provider)
        #expect(outcome.step == .local(position: 900, duration: 900))
        #expect(provider.writes == 0, "the mark went to a source that writes nothing")
        #expect(ListeningStore.mark(entry.id)?.position == 900, "the mark is gone at the next start")
    }

    @Test("the player takes the door for a book: if refused, state and mark stay, if written, the mark stands")
    func thePlayerTakesTheDoor() async {
        let entry = book("player")
        let refusing = AnsweringProvider(writeError: APIError.http(404, "gone"))
        let model = PlayerViewModel(provider: refusing, stats: OwnStats.make())
        model.item = LibraryItemDetail(id: entry.id, media: Self.media(entry.id), userMediaProgress: nil)
        model.duration = 900
        model.currentTime = 300
        let coordinator = CoordinatorRig.make(provider: refusing)
        let refusal = await model.markWithTheBookDoor(entry.item, coordinator: coordinator, libraryViewModel: nil)
        let queuedAfterRefusal = SyncQueue.shared.hasPendingUpdate(itemId: entry.id)
        #expect(refusal != nil, "the person hears nothing")
        #expect(!model.isFinished && model.currentTime == 300, "a refused mark moved the player")
        #expect(!queuedAfterRefusal)

        let writing = AnsweringProvider()
        let written = PlayerViewModel(provider: writing, stats: OwnStats.make())
        written.item = LibraryItemDetail(id: entry.id, media: Self.media(entry.id), userMediaProgress: nil)
        written.duration = 900
        written.currentTime = 300
        let answer = await written.markWithTheBookDoor(entry.item, coordinator: CoordinatorRig.make(provider: writing),
                                                       libraryViewModel: nil)
        #expect(answer == nil)
        #expect(written.isFinished, "the written mark does not show in the player")
        #expect(writing.writes == 1)
    }

}
#endif
