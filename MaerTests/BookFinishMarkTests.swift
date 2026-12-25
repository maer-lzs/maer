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
                == .local(position: ProgressMark.playedSentinel, duration: 0), "a finished mark without a known length needs none to count")
        #expect(BookFinishMark.step(keptHere: true, target: false, fetch: .failed, knownDuration: 600, knownFraction: 1)
                == .local(position: 0, duration: 600))
        #expect(BookFinishMark.step(keptHere: false, target: true, fetch: .fresh(duration: 900, currentTime: 300),
                                    knownDuration: 800, knownFraction: 0.5)
                == .send(currentTime: 900, duration: 900), "the server's own numbers lead, the whole record goes")
        #expect(BookFinishMark.step(keptHere: false, target: false, fetch: .fresh(duration: 900, currentTime: 300),
                                    knownDuration: 800, knownFraction: 0.5)
                == .send(currentTime: 299, duration: 900), "unmarking keeps the real position, a second earlier")
        #expect(BookFinishMark.step(keptHere: false, target: false, fetch: .offline, knownDuration: 800, knownFraction: 0.5)
                == .queue(currentTime: 399, duration: 800), "offline the decision is queued with the known values")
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

        func mark(_ entry: LibraryEntry, target: Bool = true, progress: BookProgress? = nil, by provider: any AudioProvider,
                  library: LibraryViewModel? = nil) async -> BookFinishMark.Outcome {
            await BookFinishMark.apply(entry, target: target, progress: progress, provider: provider,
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
        // The place it was heard to is no length.
        #expect(outcome.step == .local(position: ProgressMark.playedSentinel, duration: 0))
        #expect(outcome.reason == nil)
        let stored = ListeningStore.backup(id) ?? []
        #expect(ProgressMark.isPlayed(stored: stored, currentDuration: 0, tail: 0), "the mark does not count as played: \(stored)")
        #expect(ProgressMark.isPlayed(stored: stored, currentDuration: 5_400, tail: 0), "the mark is gone once the length is known")
    }

    @Test("a mark that reached the server takes the older one from the queue, which would undo it at the next flush")
    func aSentMarkRetiresTheQueuedOne() async {
        let entry = book("retired")
        let door = Door()
        await door.sync.enqueue(itemId: entry.id, currentTime: 900, duration: 900, isFinished: true)
        #expect(door.sync.hasPendingUpdate(itemId: entry.id), "the precondition: a finished mark waits")
        _ = await door.mark(entry, target: false, by: AnsweringProvider())
        #expect(!door.sync.hasPendingUpdate(itemId: entry.id), "the older mark is still sent after the newer one")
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
        /// What happens while the title is asked for; its error is the answer.
        var duringFetch: (() throws -> Void)?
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
            try duringFetch?()
            return LibraryItemDetail(id: itemId, media: BookFinishMarkTests.media(itemId),
                                     userMediaProgress: MediaProgress(currentTime: 300, duration: 900, progress: nil,
                                                                      isFinished: false, lastUpdate: nil))
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            writes += 1
            lastFinished = isFinished
            duringWrite?()
            if let writeError { throw writeError }
        }
        /// What happens while the mark is on its way.
        var duringWrite: (() -> Void)?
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

    /// Another user takes the place at the server of a family.
    private static func signIn(_ prefix: String, as user: String) {
        switch prefix {
        case "sub:album":
            AppStorageKeys.subsonicServerURLValue = "https://music.example"
            AppStorageKeys.subsonicUsernameValue = user
        case "jf:book":
            AppStorageKeys.jellyfinServerURLValue = "https://jelly.example"
            AppStorageKeys.jellyfinUsernameValue = user
        default:
            MusicAccountSwitch.noteAudiobookshelfSwitch()
        }
    }

    @Test("another user signs in while the mark asks for the title: it is neither written nor queued, whatever the answer; a sign-in at another server leaves it alone",
          arguments: ["sub:album", "jf:book", "abs"], [false, true])
    func aMarkOfTheAccountBefore(prefix: String, offline: Bool) async throws {
        let families = ["sub:album", "jf:book", "abs"]
        for switched in families {
            families.forEach { Self.signIn($0, as: "anna") }
            let entry = book(prefix)
            let door = Door()
            door.upNext.playLast(entry.id)
            let provider = AnsweringProvider()
            provider.duringFetch = {
                Self.signIn(switched, as: "ben")
                if offline { throw URLError(.notConnectedToInternet) }
            }
            let outcome = await door.mark(entry, by: provider)
            if switched == prefix {
                #expect(outcome.step == .refuse && outcome.reason != nil, "the person hears nothing: \(outcome.step)")
                #expect(provider.writes == 0, "the mark went into the next account")
                #expect(!door.sync.hasPendingUpdate(itemId: entry.id), "the mark waits for the next account")
                #expect(door.upNext.contains(entry.id), "a mark nobody wrote took the title out of Up Next")
            } else {
                #expect(provider.writes == (offline ? 0 : 1), "\(switched) silenced \(prefix)")
                #expect(door.sync.hasPendingUpdate(itemId: entry.id) == offline, "\(switched) silenced \(prefix)")
            }
        }
    }

    @Test("a write that fails while another user signs in at the music server waits for the user of the tap and goes out with nobody else's access",
          arguments: ["sub:album", "jf:book"])
    func aFailedWriteWaitsForItsOwnUser(prefix: String) async {
        Self.signIn(prefix, as: "anna")
        let entry = book(prefix)
        let door = Door()
        let provider = AnsweringProvider(writeError: URLError(.networkConnectionLost))
        provider.duringWrite = { Self.signIn(prefix, as: "ben") }
        _ = await door.mark(entry, by: provider)
        #expect(provider.writes == 1, "the precondition: the write was tried")
        let api = SyncQueueSwitchTests.API()
        await door.sync.flush { _ in ProgressTarget(key: "music", client: api) }
        #expect(api.written.isEmpty, "the mark went into the next account")
        #expect(door.sync.pendingUpdate(itemId: entry.id) == nil, "the next user sees the mark")
        Self.signIn(prefix, as: "anna")
        await door.sync.flush { _ in ProgressTarget(key: "music", client: api) }
        #expect(api.written == [entry.id], "the mark of the first user is lost")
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

    @Test("the clock of the device is behind: a mark kept on the device wins against the stand it answers", arguments: [true, false])
    func theMarkKeptHereIsTheLaterOne(finished: Bool) async {
        let entry = book("local:finish-stamp-\(UUID().uuidString)")
        let ahead = Date().timeIntervalSince1970 * 1000 + 3_600_000
        ListeningStore.store(entry.id, entry: [finished ? 300 : 900, ahead, 900], epoch: nil)
        defer { ListeningStore.clearBackup(entry.id) }
        _ = await Door().mark(entry, target: finished, by: AnsweringProvider(keepsMarksOnDevice: true))
        #expect((ListeningStore.mark(entry.id)?.updatedAtMs ?? 0) > ahead)
        #expect(ListeningStore.mark(entry.id)?.position == (finished ? 900 : 0))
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

    /// The accounts at the tap and at the answer, and whether the line is
    /// still the listener's.
    @Test("a mark whose answer comes under another account stands in no history of that one; the first sign-in and a sign-out keep it",
          arguments: [("account-a", "account-b", false), ("account-a", "account-a", true), (nil, "account-a", true), ("account-a", nil, true)] as [(String?, String?, Bool)])
    func aMarkStaysOutOfTheNextHistory(tapped: String?, answered: String?, kept: Bool) async throws {
        let id = "finish-switch-\(UUID().uuidString)"
        var account = tapped
        let folder = try OwnFolder()
        defer { folder.remove() }
        let database = folder.database()
        let history = ListenHistory(database: database, identity: { account })
        let provider = MockProvider()
        provider.details[id] = LibraryItemDetail(id: id, media: Self.media(id), userMediaProgress: nil)
        provider.now = { account = answered; return 1_000 }
        let entry = LibraryEntry(item: LibraryItem(id: id, media: Self.media(id), addedAt: nil), progress: nil)
        let outcome = await BookFinishMark.apply(entry, target: true, progress: nil, provider: provider,
                                                 coordinator: CoordinatorRig.make(provider: provider), libraryViewModel: nil,
                                                 history: history, sync: SyncQueue(storage: SyncQueueRowStorage(database: database)),
                                                 upNext: PlayQueue(isPlayable: { _ in true }))
        #expect(outcome.reason == nil && provider.writes.count == 1, "the precondition: the server took the mark")
        #expect(history.history(.book).map(\.id) == (kept ? [id] : []))
        await history.awaitPendingWrites()
    }

    @Test("a mark that lands after another person signed in at the server changes neither their list nor their Up Next; without a change it does both",
          arguments: [true, false])
    func aLateMarkStaysOutOfTheNextList(switches: Bool) async throws {
        let id = "finish-list-\(UUID().uuidString)"
        let folder = try OwnFolder()
        defer { folder.remove() }
        let database = folder.database()
        let provider = MockProvider()
        provider.details[id] = LibraryItemDetail(id: id, media: Self.media(id), userMediaProgress: nil)
        provider.now = { if switches { MusicAccountSwitch.noteAudiobookshelfSwitch() }; return 1_000 }
        // The list hears nothing of the server's own answer.
        let silent = MockProvider()
        silent.failProgress = true
        let library = LibraryViewModel(provider: silent, database: database)
        let entry = LibraryEntry(item: LibraryItem(id: id, media: Self.media(id), addedAt: nil), progress: nil)
        library._seedForUITest([entry])
        let upNext = PlayQueue(isPlayable: { _ in true })
        upNext.playLast(id)
        let outcome = await BookFinishMark.apply(entry, target: true, progress: nil, provider: provider,
                                                 coordinator: CoordinatorRig.make(provider: provider), libraryViewModel: library,
                                                 history: ListenHistory(database: database, identity: { nil }),
                                                 sync: SyncQueue(storage: SyncQueueRowStorage(database: database)), upNext: upNext)
        #expect(outcome.reason == nil && provider.writes.count == 1, "the precondition: the server took the mark")
        #expect((library.knownStand(of: id) == nil) == switches, "the list shows \(String(describing: library.knownStand(of: id)))")
        #expect(upNext.contains(id) == switches, "Up Next holds the title: \(upNext.contains(id))")
    }

    @Test("a mark kept on this device that waited for the real durations writes no stand for the next account, says so and leaves the title in Up Next; without a switch it goes through", arguments: [true, false])
    func aWaitingMarkWritesNoStandForTheNext(switches: Bool) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let database = folder.database(), id = FreeCatalog.gutenbergPrefix + "1"
        let provider = GutenbergPlaceTests.EstimatingProvider()
        provider.resolves = true
        provider.detail = LibraryItemDetail(id: id, media: Self.media(id), userMediaProgress: nil)
        provider.whileResolving = { if switches { ListeningStore.replaceForNewOwner(with: nil, where: { _ in true }) } }
        let entry = LibraryEntry(item: LibraryItem(id: id, media: Self.media(id), addedAt: nil), progress: nil)
        let upNext = PlayQueue(isPlayable: { _ in true })
        upNext.playLast(id)
        let outcome = await BookFinishMark.apply(entry, target: true, progress: nil, provider: provider,
                                                 coordinator: CoordinatorRig.make(provider: provider), libraryViewModel: nil,
                                                 history: ListenHistory(database: database, identity: { nil }),
                                                 sync: SyncQueue(storage: SyncQueueRowStorage(database: database)),
                                                 upNext: upNext)
        #expect((outcome.reason != nil) == switches, "a mark that was not written says: \(outcome.reason ?? "nothing")")
        #expect(upNext.contains(id) == switches, "Up Next holds the title: \(upNext.contains(id))")
        #expect((ListeningStore.backup(id) == nil) == switches)
    }
}
#endif
