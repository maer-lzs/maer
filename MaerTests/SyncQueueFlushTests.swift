// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// In-memory storage for tests (class: state can be inspected after the flush).
private final class MemoryStorage: SyncQueueStorage {
    var dict: [String: SyncQueue.PendingUpdate] = [:]
    func load() -> [String: SyncQueue.PendingUpdate] { dict }
    func save(_ pending: [String: SyncQueue.PendingUpdate]) { dict = pending }
    func awaitPendingWrites() async {}
    let startReadFailed = false
}

@MainActor
private final class MockAPI: ProgressSyncAPI {
    var progress: [String: BookProgress] = [:]
    var fetchError: Error?
    var updateError: Error?
    var written: [(itemId: String, currentTime: Double, isFinished: Bool)] = []
    /// Hook to simulate concurrency during the flush
    /// (e.g. the active player removes a queue entry).
    var onUpdate: ((String) async -> Void)?
    /// Runs while the server's states are asked, before they come back.
    var onFetch: (() async -> Void)?

    func fetchAllProgress() async throws -> [String: BookProgress] {
        if let fetchError { throw fetchError }
        await onFetch?()
        return progress
    }

    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
        if let updateError { throw updateError }
        await onUpdate?(itemId)
        written.append((itemId, currentTime, isFinished))
    }
}

private func offlineError() -> Error {
    NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
}

/// Tests for the flush procedure of the SyncQueue (rules themselves: SyncRulesTests).
@MainActor
struct SyncQueueFlushTests {

    /// A store of the queue's own: no server, switch or hold an earlier run
    /// left in the app's settings reaches the witness.
    static func ownStore() -> UserDefaults {
        UserDefaults(suiteName: "flush-\(UUID().uuidString)")!
    }

    private func makeQueue() -> (SyncQueue, MemoryStorage, MockAPI) {
        let storage = MemoryStorage()
        return (SyncQueue(storage: storage, defaults: Self.ownStore()), storage, MockAPI())
    }

    // MARK: - The judge reads the queue's own store

    /// One entry queued under `server`.
    private func storage(queuedUnder server: String) -> MemoryStorage {
        let storage = MemoryStorage()
        storage.dict["book-\(UUID().uuidString)"] = SyncQueue.PendingUpdate(currentTime: 10, duration: 100, isFinished: false,
                                                                         queuedAt: 1, server: server)
        return storage
    }

    /// A queue handed a store of its own judges by that store: the server
    /// signed in to in the app's settings (here those of the case) does not
    /// hold its entries back.
    @Test("a queue on its own store judges by it, not by the server of the app's settings", .ownStores)
    func theJudgeReadsTheQueuesStore() {
        AppStorageKeys.set("https://left.example", for: AppStorageKeys.absSignedInServer)
        let own = OwnDefaults([AppStorageKeys.absSignedInServer: "https://own.example"])
        defer { own.remove() }
        func count(queuedUnder server: String) -> Int {
            SyncQueue(storage: storage(queuedUnder: server), defaults: own.defaults).sendableCount(where: { _ in true })
        }
        #expect(count(queuedUnder: "https://own.example") == 1, "the entry of the queue's own server waits for another store's")
        #expect(count(queuedUnder: "https://left.example") == 0, "an entry goes by the server of another store")
    }

    /// The app's queue judges by the app's settings: a queue on the default
    /// store holds an entry of another server back and sends one of the
    /// signed-in server, asked anew each time.
    @Test("a queue on the default store judges by the app's settings", .ownStores)
    func theDefaultStoreIsTheAppsSettings() {
        let queue = SyncQueue(storage: storage(queuedUnder: "https://own.example"))
        AppStorageKeys.set("https://other.example", for: AppStorageKeys.absSignedInServer)
        let waiting = queue.sendableCount(where: { _ in true })
        AppStorageKeys.set("https://own.example", for: AppStorageKeys.absSignedInServer)
        let sending = queue.sendableCount(where: { _ in true })
        #expect(waiting == 0, "the app's queue sends an entry of a server that is not signed in")
        #expect(sending == 1, "the app's queue holds back an entry of the signed-in server")
    }

    // MARK: - Every entry to ITS server

    /// The queue holds one entry per TITLE, and a title carries
    /// its source in the id. It nevertheless took ONE client for
    /// everything in it, and both callers passed the main provider. Since the shelf
    /// mixes secondary sources, a `jf:` position thereby landed at the
    /// library server.
    ///
    /// Two halves, and the second is the quieter one: the write went to the
    /// wrong server, AND the check „der Server gewinnt" asked
    /// the same wrong one. For a foreign book nothing stands there, a
    /// missing entry reads as „kein Serverstand", and the protection
    /// silently fell away.
    @Test("every entry goes to the server that its id belongs to")
    func eachEntryGoesToTheServerThatOwnsIt() async {
        let storage = MemoryStorage()
        let queue = SyncQueue(storage: storage, defaults: Self.ownStore())
        let main = MockAPI()
        let other = MockAPI()
        await queue.enqueue(itemId: "mine", currentTime: 100, duration: 1000, isFinished: false)
        await queue.enqueue(itemId: "jf:book:x", currentTime: 200, duration: 1000, isFinished: false)

        await queue.flush { id in
            id.hasPrefix("jf:") ? ProgressTarget(key: "jf", client: other)
                                : ProgressTarget(key: "main", client: main)
        }

        #expect(main.written.map(\.itemId) == ["mine"], "der Haupt-Server bekommt NUR seine Kennung")
        #expect(other.written.map(\.itemId) == ["jf:book:x"], "das fremde Buch geht an seinen eigenen Server")
        #expect(storage.dict.isEmpty, "beide sind gelandet und damit aus der Warteschlange")
    }

    /// The second half, on its own: the stale check asks the same server
    /// as the write. Otherwise a foreign stand wins from a server that
    /// does not know the title at all, or it falls away entirely.
    @Test("the stale check asks the server that has the title")
    func theStaleCheckAsksTheOwningServer() async {
        let storage = MemoryStorage()
        let queue = SyncQueue(storage: storage, defaults: Self.ownStore())
        let main = MockAPI()
        let other = MockAPI()
        // The ids are chosen so that the one of the MAIN server comes first:
        // whoever fetches the stand once for all fetches its own. Otherwise
        // the case would hang on the order of a dictionary, and a
        // moody probe measures nothing.
        //
        // The wrong server claims the foreign book is almost finished. If
        // it is asked, the entry counts as stale and disappears; if
        // the right one is asked, it knows nothing of it and the position goes
        // out, where it belongs.
        main.progress["z-jf:book:x"] = BookProgress(fraction: 0.9, isFinished: false, lastUpdate: 0)
        await queue.enqueue(itemId: "a-mine", currentTime: 100, duration: 1000, isFinished: false)
        await queue.enqueue(itemId: "z-jf:book:x", currentTime: 100, duration: 1000, isFinished: false)

        await queue.flush { id in
            id.hasPrefix("z-jf:") ? ProgressTarget(key: "jf", client: other)
                                  : ProgressTarget(key: "main", client: main)
        }

        #expect(other.written.map(\.itemId) == ["z-jf:book:x"],
                "der eigene Server kennt keinen weiteren Stand, also geht die Position hinaus")
        #expect(main.written.map(\.itemId) == ["a-mine"], "und der andere bekommt nur seinen eigenen")
        #expect(storage.dict.isEmpty, "beide sind gelandet")
    }

    @Test("an id without an owner is kept, not offered to just anybody")
    func anEntryWithoutAnOwnerIsKept() async {
        let storage = MemoryStorage()
        let queue = SyncQueue(storage: storage, defaults: Self.ownStore())
        let main = MockAPI()
        await queue.enqueue(itemId: "niemand:1", currentTime: 100, duration: 1000, isFinished: false)

        await queue.flush { id in
            id.hasPrefix("niemand:") ? nil : ProgressTarget(key: "main", client: main)
        }

        #expect(main.written.isEmpty, "niemand besitzt die Kennung, also geht sie an niemanden")
        #expect(storage.dict["niemand:1"] != nil, "und sie bleibt, statt still verworfen zu werden")
    }

    @Test("a server that does not answer does not hold up the others")
    func oneUnreachableServerDoesNotHoldUpTheOthers() async {
        let storage = MemoryStorage()
        let queue = SyncQueue(storage: storage, defaults: Self.ownStore())
        let main = MockAPI()
        let other = MockAPI()
        other.fetchError = offlineError()
        await queue.enqueue(itemId: "mine", currentTime: 100, duration: 1000, isFinished: false)
        await queue.enqueue(itemId: "jf:book:x", currentTime: 200, duration: 1000, isFinished: false)

        await queue.flush { id in
            id.hasPrefix("jf:") ? ProgressTarget(key: "jf", client: other)
                                : ProgressTarget(key: "main", client: main)
        }

        #expect(main.written.map(\.itemId) == ["mine"], "der erreichbare Server bekommt seine Eintraege")
        #expect(storage.dict["jf:book:x"] != nil, "der unerreichbare behaelt seine, fuer den naechsten Lauf")
        #expect(storage.dict["mine"] == nil)
    }

    @Test func flushSendsAndRemovesPendingUpdate() async {
        let (queue, storage, api) = makeQueue()
        await queue.enqueue(itemId: "a", currentTime: 100, duration: 1000, isFinished: false)

        await queue.flush { _ in ProgressTarget(key: "fake", client: api) }

        #expect(api.written.count == 1)
        #expect(api.written[0].itemId == "a")
        #expect(api.written[0].currentTime == 100)
        #expect(storage.dict.isEmpty)
    }

    @Test("Server further ahead → discard the stale entry instead of writing")
    func flushDropsStaleUpdate() async {
        let (queue, storage, api) = makeQueue()
        await queue.enqueue(itemId: "a", currentTime: 100, duration: 1000, isFinished: false)
        api.progress = ["a": BookProgress(fraction: 0.5, isFinished: false, lastUpdate: 0)]

        await queue.flush { _ in ProgressTarget(key: "fake", client: api) }

        #expect(api.written.isEmpty)
        #expect(storage.dict.isEmpty)
    }

    @Test("a waiting 0 without a duration does not override the server's time, even with a stale fraction")
    func flushDropsAQueuedZeroWithoutDuration() async {
        let (queue, storage, api) = makeQueue()
        await queue.enqueue(itemId: "a", currentTime: 0, duration: 0, isFinished: false)
        api.progress = ["a": BookProgress(fraction: 0, isFinished: false, lastUpdate: 0, currentTime: 3000)]

        await queue.flush { _ in ProgressTarget(key: "fake", client: api) }

        #expect(api.written.isEmpty)
        #expect(storage.dict.isEmpty)
    }

    @Test("a server entry without a known position keeps the waiting stand in the queue")
    func flushHoldsAgainstAnUnknownServerPosition() async {
        let (queue, storage, api) = makeQueue()
        await queue.enqueue(itemId: "a", currentTime: 100, duration: 0, isFinished: false)
        api.progress = ["a": BookProgress(fraction: 0.9, isFinished: false, lastUpdate: 0)]

        await queue.flush { _ in ProgressTarget(key: "fake", client: api) }

        #expect(api.written.isEmpty)
        #expect(storage.dict["a"]?.currentTime == 100)
    }

    @Test("finished updates are also written when the server is further along")
    func flushKeepsFinishedUpdates() async {
        let (queue, _, api) = makeQueue()
        await queue.enqueue(itemId: "a", currentTime: 100, duration: 1000, isFinished: true)
        api.progress = ["a": BookProgress(fraction: 0.9, isFinished: false, lastUpdate: 0)]

        await queue.flush { _ in ProgressTarget(key: "fake", client: api) }

        #expect(api.written.count == 1)
        #expect(api.written[0].isFinished)
    }

    @Test("If the server stand fetch fails, nothing is written blindly")
    func flushAbortsWhenFetchFails() async {
        let (queue, storage, api) = makeQueue()
        await queue.enqueue(itemId: "a", currentTime: 100, duration: 1000, isFinished: false)
        api.fetchError = offlineError()

        await queue.flush { _ in ProgressTarget(key: "fake", client: api) }

        #expect(api.written.isEmpty)
        #expect(storage.dict.count == 1)
    }

    @Test("A failed write stays in the queue (next attempt)")
    func flushKeepsEntryOnWriteFailure() async {
        let (queue, storage, api) = makeQueue()
        await queue.enqueue(itemId: "a", currentTime: 100, duration: 1000, isFinished: false)
        api.updateError = offlineError()

        await queue.flush { _ in ProgressTarget(key: "fake", client: api) }

        #expect(storage.dict.count == 1)
    }

    @Test("Entries completed in parallel by the player are skipped")
    func flushSkipsEntriesRemovedMidFlight() async {
        let (queue, storage, api) = makeQueue()
        await queue.enqueue(itemId: "a", currentTime: 100, duration: 1000, isFinished: false)
        await queue.enqueue(itemId: "b", currentTime: 200, duration: 1000, isFinished: false)
        // At the first write the player removes the respective other entry.
        api.onUpdate = { written in
            let other = written == "a" ? "b" : "a"
            let seen = await queue.pendingUpdate(itemId: other)
            await queue.remove(itemId: other, ifStill: seen)
        }

        await queue.flush { _ in ProgressTarget(key: "fake", client: api) }

        // Only one written. The other was gone at the second pass.
        #expect(api.written.count == 1)
        #expect(storage.dict.isEmpty)
    }

    /// The player writes, and while its write is on the way the detail
    /// sheet queues "marked as heard" for the same book (its own write
    /// failed). The player's success may take only what it saw before.
    @Test("a decision queued during the player's write survives its success")
    func aDecisionQueuedDuringTheWriteSurvives() async {
        let (queue, storage, _) = makeQueue()
        // Nothing waited when the write started.
        let sawNothing = await queue.pendingUpdate(itemId: "book")
        await queue.enqueue(itemId: "book", currentTime: 900, duration: 900, isFinished: true)
        await queue.remove(itemId: "book", ifStill: sawNothing)
        #expect(storage.dict["book"]?.isFinished == true, "the decision queued meanwhile stays")

        // An older entry waited; the decision replaced it meanwhile.
        let older = await queue.pendingUpdate(itemId: "book")
        await queue.enqueue(itemId: "book", currentTime: 0, duration: 900, isFinished: false)
        await queue.remove(itemId: "book", ifStill: older)
        #expect(storage.dict["book"]?.isFinished == false, "the newer decision stays too")

        // What the writer saw and nothing replaced: that one leaves.
        let current = await queue.pendingUpdate(itemId: "book")
        await queue.remove(itemId: "book", ifStill: current)
        #expect(storage.dict["book"] == nil)
    }

    /// Both writes of the player hand over what they saw; an unconditional
    /// removal there was the way a decision got lost.
    @Test("the player removes only what it saw before its write: the round of its stand and its mark", .heldTrack, .ownStores,
          .timeLimit(.minutes(1)), arguments: [true, false], [true, false])
    func thePlayerRemovesOnlyWhatItSaw(byTheMark: Bool, newerMeanwhile: Bool) async throws {
        let id = "player-queue-\(UUID().uuidString)"
        defer {
            ListeningStore.clearBackup(id)
            ListeningStore.forgetUserDeleted(id)
        }
        let source = HaltStandTests.Server(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        model.listenHistory = ListenHistory(database: OwnDatabase.make(), identity: { nil })
        await model.load(item: try await source.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        #expect(model.startSourceResolved, "the precondition: the server answered the start")

        let storage = MemoryStorage()
        model.syncQueue = SyncQueue(storage: storage, defaults: AppStorageKeys.store)
        let older = SyncQueue.PendingUpdate(currentTime: 10, duration: 60, isFinished: false, queuedAt: 1)
        let newer = SyncQueue.PendingUpdate(currentTime: 60, duration: 60, isFinished: true,
                                            queuedAt: Date().timeIntervalSince1970 * 1000 + 60_000)
        storage.dict[id] = older
        var written: [Double] = []
        source.write = { _, currentTime, _, _ in
            written.append(currentTime)
            if newerMeanwhile { storage.dict[id] = newer }
        }
        // The place without its engine: the file of this server never plays.
        model.player = nil
        model.currentTime = 20
        if byTheMark {
            model.isFinished = true
            await model.toggleFinished()
            #expect(!model.isFinished, "the precondition: the mark went through")
        } else {
            model.isPlaying = true
            await model.syncProgress(.seek)
        }
        #expect(written == [byTheMark ? 19 : 20], "the precondition: one write went out: \(written)")
        #expect(storage.dict[id] == (newerMeanwhile ? newer : nil),
                newerMeanwhile ? "the write took a decision it never saw" : "the stand the write supersedes still waits")
        model.isPlaying = false
        model.stop()
        // may be nil: a stop of a silent player keeps no round, nothing is asked of it here
        await model.stopRound?.value
    }

    /// A newer position for the same title, queued while the older one is
    /// on its way to the server, stays: only the entry that was sent leaves.
    @Test("A stand of the same title newly queued during sending stays")
    func aNewerUpdateQueuedWhileSendingStays() async {
        let (queue, storage, api) = makeQueue()
        await queue.enqueue(itemId: "a", currentTime: 100, duration: 1000, isFinished: false)
        api.onUpdate = { _ in
            await queue.enqueue(itemId: "a", currentTime: 300, duration: 1000, isFinished: false)
        }

        await queue.flush { _ in ProgressTarget(key: "fake", client: api) }

        #expect(api.written.map(\.currentTime) == [100], "the precondition: the older one was sent")
        #expect(storage.dict["a"]?.currentTime == 300, "the newer position waits for the next flush")
    }

    /// A newer position queued while the flush asks the server is not
    /// overwritten by the older one the flush read: only the entry that was
    /// read may go out, and it is no longer the queued one.
    @Test("a stand newly queued during the fetch is not overwritten with the old one")
    func aNewerUpdateQueuedWhileFetchingIsNotOvertaken() async {
        let (queue, storage, api) = makeQueue()
        await queue.enqueue(itemId: "a", currentTime: 100, duration: 1000, isFinished: false)
        api.onFetch = {
            await queue.enqueue(itemId: "a", currentTime: 300, duration: 1000, isFinished: false)
        }

        await queue.flush { _ in ProgressTarget(key: "fake", client: api) }

        #expect(!api.written.map(\.currentTime).contains(100), "the older position overtook the newer one")
        #expect(storage.dict["a"]?.currentTime == 300, "the newer position waits for the next flush")
    }

    /// A send that failed keeps its entry and says why, in the shape the
    /// bookmark queue uses: a reason without an address or a token.
    /// The question for the server's states one step before follows the same rule.
    @Test("a failed send stays in the queue and says why, and so does a failed question before it", arguments: [true, false])
    func aFailedSendSaysWhy(atTheSend: Bool) async throws {
        let (queue, storage, api) = makeQueue()
        await queue.enqueue(itemId: "a", currentTime: 100, duration: 1000, isFinished: false)
        // A domain of this case, and an address no line may carry.
        let domain = "flush-witness-\(UUID().uuidString)"
        let error = NSError(domain: domain, code: 71,
                            userInfo: [NSURLErrorFailingURLStringErrorKey: "https://private.example/api?token=secret"])
        if atTheSend { api.updateError = error } else { api.fetchError = error }
        let since = Date()

        await queue.flush { _ in ProgressTarget(key: "fake", client: api) }

        #expect(storage.dict["a"] != nil, "the entry left the queue unsent")
        let said = try AppLogLines.library(since: since, prefix: "SYNCQUEUE ").filter { $0.contains(domain) }
        let expected = atTheSend ? "SYNCQUEUE send stays queued: \(domain)=71"
                                 : "SYNCQUEUE fetch failed, entries stay queued: \(domain)=71"
        #expect(said == [expected], "the failure is silent or says more than its reason")
    }
}
#endif
