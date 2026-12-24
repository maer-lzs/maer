// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The server named another device's newer place, and the player is on its
/// way there. Until it stands there nothing of the older place here goes to
/// the server or is kept for the next start, and a jump of the person wins.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(3)))
struct AdoptionWindowTests {
    /// Where the player is when the answer names the other device's place.
    enum Begins: CaseIterable, Sendable { case atAnOpenStart, inTheMiddle }

    /// A progress server with a title of two silent files of a minute each.
    private final class Server: AudioProvider {
        let file: String
        var position = 5.0
        var lastUpdate = RestoreAsksFirstTests.ago(60)
        var writes: [Double] = []
        /// Whether it can name the address of a track now.
        var namesAddresses = true
        var itemId = ""
        /// The next write waits on its way until the case lets it land.
        var holdsNextWrite = false
        private var onItsWay: CheckedContinuation<Void, Never>?
        var holdsAWrite: Bool { onItsWay != nil }
        init(file: String) { self.file = file }
        var providerId: String { "adoption-window" }
        var keepsMarksOnDevice: Bool { false }
        var capabilities: ProviderCapabilities { [.progressSync] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func detail(position: Double, lastUpdate: Double) -> LibraryItemDetail {
            LibraryItemDetail(
                id: itemId,
                media: LibraryItemMedia(metadata: nil, duration: 120, chapters: nil, tracks: (0..<2).map {
                    ABSAudioTrack(index: $0, startOffset: Double($0) * 60, duration: 60, contentUrl: file, metadata: nil)
                }),
                userMediaProgress: MediaProgress(currentTime: position, duration: 120, progress: nil,
                                                 isFinished: false, lastUpdate: lastUpdate))
        }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { detail(position: position, lastUpdate: lastUpdate) }
        func serverMoment(itemId: String) async throws -> Double? { lastUpdate }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { namesAddresses ? URL(fileURLWithPath: contentPath) : nil }
        func fetchAllProgress() async throws -> [String: BookProgress] {
            [itemId: BookProgress(fraction: position / 120, isFinished: false, lastUpdate: lastUpdate, currentTime: position)]
        }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            if holdsNextWrite {
                holdsNextWrite = false
                await withCheckedContinuation { onItsWay = $0 }
            }
            if refusesWrites { throw URLError(.networkConnectionLost) }
            position = currentTime
            lastUpdate = max(Date().timeIntervalSince1970 * 1000, lastUpdate + 1)
            writes.append(currentTime)
        }
        var refusesWrites = false
        func letTheWriteLand() {
            onItsWay?.resume()
            onItsWay = nil
        }
        /// Another device wrote.
        func anotherDevice(at place: Double, minutesAgo: Double) {
            position = place
            lastUpdate = RestoreAsksFirstTests.ago(minutesAgo)
        }
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// A queue in memory whose next write to the disk can be held.
    private final class Held: SyncQueueStorage {
        var entries: [String: SyncQueue.PendingUpdate] = [:]
        var holdsNextWrite = false
        private var waiting: CheckedContinuation<Void, Never>?
        var holds: Bool { waiting != nil }
        func load() -> [String: SyncQueue.PendingUpdate] { entries }
        func save(_ pending: [String: SyncQueue.PendingUpdate]) { entries = pending }
        func awaitPendingWrites() async {
            if holdsNextWrite {
                holdsNextWrite = false
                await withCheckedContinuation { waiting = $0 }
            }
        }
        func letGo() {
            waiting?.resume()
            waiting = nil
        }
        let startReadFailed = false
    }

    private struct Rig {
        let server: Server
        let storage: Held
        let model: PlayerViewModel
        let id: String
        private let engine = HeldJumpPlayer()
        var waits: Double? { storage.entries[id]?.currentTime }
        var kept: Double? { ListeningStore.backup(id)?.first }

        /// The title plays at `place`, and the clock of the sync ticks.
        func ticks(at place: Double) async {
            model.isPlaying = true
            model.currentTime = place
            await model.syncProgress(.tick)
            model.isPlaying = false
        }

        /// The place lies behind, in the first file, whose address cannot be
        /// named now; the next try can.
        func missesTheWayBack() async throws {
            server.namesAddresses = false
            await model.reconcileWithServer()
            try #require(model.currentTime == 90 && !model.startSourceResolved, "the precondition: the place could not be built")
            server.namesAddresses = true
        }

        /// The mark of the player for a book, through the door of the pages.
        func marksTheBook() async {
            let book = LibraryItem(id: id, media: model.item?.media, addedAt: nil)
            _ = await model.markWithTheBookDoor(book, coordinator: CoordinatorRig.make(provider: server), libraryViewModel: nil)
        }

        /// The title plays on, and the clock keeps its place on the device.
        func playsOn(to place: Double) async {
            await ticks(at: place)
            model.isPlaying = true
            // The player's own clock may have moved it since the tick.
            model.currentTime = place
            model.saveLocalStand(id)
            model.pause()
        }

        /// Asked right after the task of the answer was made, before it runs:
        /// the jump of that task waits until `lands`.
        func untilItJumps() async throws {
            engine.holdNextJump()
            model.player = engine
            for _ in 0..<100_000 where !model._testJumps { await Task.yield() }
            try #require(model._testJumps, "the precondition: the player is on its way")
        }

        /// The held jump arrives, and the answer goes on to its end.
        func lands(_ answer: Task<Void, Never>) async {
            engine.letItLand()
            await answer.value
        }

        func flush() async {
            await model.syncQueue.flush(targetFor: { _ in ProgressTarget(key: "adoption-window", client: server) })
        }

        /// The next try can name the address of every track.
        func asksAgainWithAddresses() {
            model.reconcilePause = { [server] _ in server.namesAddresses = true }
        }
    }

    private static func player(_ server: Server, _ storage: Held, downloads: DownloadManager = .shared) -> PlayerViewModel {
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true },
                                    downloads: downloads, stats: OwnStats.make())
        model.syncQueue = SyncQueue(storage: storage, defaults: AppStorageKeys.store)
        return model
    }

    /// Another device wrote `place`, five minutes ago; this one asks next. It
    /// began at `own`, else near the beginning.
    private static func with(_ begins: Begins, own: Double? = nil, other place: Double = 45, namespace: String = "",
                             _ body: (Rig) async throws -> Void) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("adoption-\(UUID().uuidString).wav")
        try SilentAudio.wav(seconds: 60).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) } // bearable, because the system clears its temporary folder
        let id = "\(namespace)adoption-\(UUID().uuidString)"
        let server = Server(file: file.path)
        server.itemId = id
        if let own { server.position = own }
        let storage = Held()
        let model = player(server, storage)
        defer { storage.letGo(); model.stop(); ListeningStore.clearBackup(id) }
        switch begins {
        case .atAnOpenStart:
            await model.load(item: server.detail(position: own ?? 2, lastUpdate: RestoreAsksFirstTests.ago(600)), isOfflineFallback: true)
        case .inTheMiddle:
            await model.load(item: try await server.fetchItemDetail(itemId: id))
            await model.reconcileWithServer()
        }
        try #require(model.startSourceResolved == (begins == .inTheMiddle), "the precondition: \(begins)")
        server.anotherDevice(at: place, minutesAgo: 5)
        try await body(Rig(server: server, storage: storage, model: model, id: id))
    }

    @Test("a tick on the way to the other device's place waits, and does not go out after the arrival either", arguments: Begins.allCases)
    func aTickOnTheWayWaits(_ begins: Begins) async throws {
        try await Self.with(begins) { rig in
            let answer = Task { await rig.model.reconcileWithServer() }
            try await rig.untilItJumps()
            await rig.ticks(at: 31)
            #expect(rig.server.writes.isEmpty, "written on the way: \(rig.server.writes)")
            #expect(rig.waits == nil, "the place that lost waits for the server")
            await rig.lands(answer)
            #expect(rig.model.currentTime == 45 && rig.model.startSourceResolved, "the title stands at \(rig.model.currentTime)")
            #expect(rig.model.lastSyncedTime == 45)
            #expect(rig.waits == nil, "the place that lost still waits")
            await rig.flush()
            #expect(rig.server.position == 45 && rig.server.writes.isEmpty, "the server holds \(rig.server.position)")
            await rig.ticks(at: 52)
            #expect(rig.server.writes == [52], "after the arrival the ticks do not write: \(rig.server.writes)")
        }
    }

    /// The older stand in the queue goes first, and that is a write to the disk.
    @Test("a tick between the answer and the jump waits as well")
    func aTickBeforeTheJumpWaits() async throws {
        try await Self.with(.atAnOpenStart) { rig in
            rig.model.openStandMs = RestoreAsksFirstTests.ago(20)
            rig.storage.entries[rig.id] = SyncQueue.PendingUpdate(currentTime: 20, duration: 120, isFinished: false,
                                                                  queuedAt: RestoreAsksFirstTests.ago(20))
            rig.storage.holdsNextWrite = true
            let answer = Task { await rig.model.reconcileWithServer() }
            try #require(await eventually("the removal is on its way to the disk") { rig.storage.holds })
            await rig.ticks(at: 31)
            #expect(rig.server.writes.isEmpty, "written before the jump: \(rig.server.writes)")
            #expect(rig.waits == nil, "the place that lost waits for the server")
            rig.storage.letGo()
            await answer.value
            #expect(rig.model.currentTime == 45 && rig.waits == nil)
            #expect(rig.server.position == 45 && rig.server.writes.isEmpty, "the server holds \(rig.server.position)")
        }
    }

    enum Halt: CaseIterable, Sendable { case pause, stop }

    @Test("a pause or a stop on the way writes and keeps nothing of the older place", arguments: Begins.allCases, Halt.allCases)
    func aHaltOnTheWay(_ begins: Begins, _ halt: Halt) async throws {
        try await Self.with(begins) { rig in
            let answer = Task { await rig.model.reconcileWithServer() }
            try await rig.untilItJumps()
            rig.model.isPlaying = true
            rig.model.currentTime = 31
            switch halt {
            case .pause: rig.model.pause()
            case .stop: rig.model.stop()
            }
            #expect(rig.kept != 31, "the next start would begin at the place that lost")
            try await TaskWait.required(halt == .pause ? rig.model.pauseRound : rig.model.stopRound, "the round of the halt")
            await rig.lands(answer)
            #expect(rig.model.currentTime == 45, "the title stands at \(rig.model.currentTime)")
            #expect(rig.server.position == 45 && rig.server.writes.allSatisfy { $0 == 45 }, "\(rig.server.writes)")
            #expect(rig.waits != 31 && rig.kept != 31, "the place that lost is still here")
        }
    }

    /// The clock kept 31 a moment before the answer, later than the other
    /// device wrote, and the app ends before the jump lands.
    @Test("the app ends on the way: the next start begins at the other device's place and sends nothing", arguments: Begins.allCases)
    func theAppEndsOnTheWay(_ begins: Begins) async throws {
        try await Self.with(begins) { rig in
            ListeningStore.record(rig.id, position: 31, duration: 120, atMs: RestoreAsksFirstTests.ago(0))
            let answer = Task { await rig.model.reconcileWithServer() }
            try await rig.untilItJumps()
            #expect(rig.kept != 31, "the device still keeps the place that lost")
            await rig.ticks(at: 31)
            let left = rig.storage.entries
            await rig.lands(answer)

            let storage = Held()
            storage.entries = left
            let next = Self.player(rig.server, storage)
            defer { next.stop() }
            await next.load(item: try await rig.server.fetchItemDetail(itemId: rig.id))
            await next.syncQueue.flush(targetFor: { _ in ProgressTarget(key: "adoption-window", client: rig.server) })
            #expect(next.currentTime == 45, "the next start begins at \(next.currentTime)")
            #expect(rig.server.position == 45 && rig.server.writes.isEmpty, "\(rig.server.writes)")
        }
    }

    /// 8 lies in the file that plays, 70 in the next one.
    @Test("a jump of the person on the way wins, here and at the server", arguments: Begins.allCases, [8.0, 70])
    func aJumpOfThePerson(_ begins: Begins, to place: Double) async throws {
        try await Self.with(begins) { rig in
            let answer = Task { await rig.model.reconcileWithServer() }
            try await rig.untilItJumps()
            await rig.model.seek(to: place)
            await rig.lands(answer)
            #expect(rig.model.currentTime == place, "the title stands at \(rig.model.currentTime)")
            #expect(rig.server.position == place && rig.model.startSourceResolved, "the server holds \(rig.server.position)")
            await rig.model.reconcileWithServer()
            #expect(rig.model.currentTime == place, "the next answer takes the person's jump back: \(rig.model.currentTime)")
        }
    }

    /// The rule is `SyncRules.winsOnTheWay`: another answer to the question
    /// changes its line and this case.
    @Test("a tap on a skip key on the way wins like a chosen place", arguments: Begins.allCases)
    func aSkipOfThePerson(_ begins: Begins) async throws {
        try await Self.with(begins) { rig in
            let answer = Task { await rig.model.reconcileWithServer() }
            try await rig.untilItJumps()
            rig.model.currentTime = 10
            rig.model.skip(by: 15)
            await rig.lands(answer)
            await eventually("the skip is written") { rig.server.position == 25 }
            #expect(rig.model.currentTime == 25 && rig.server.writes == [25], "the title stands at \(rig.model.currentTime)")
        }
    }

    // MARK: The other device went back

    @Test("the app ends on the way to an earlier place: the queue sends nothing over it", arguments: Begins.allCases)
    func theAppEndsOnTheWayBack(_ begins: Begins) async throws {
        try await Self.with(begins, own: 20, other: 2) { rig in
            let answer = Task { await rig.model.reconcileWithServer() }
            try await rig.untilItJumps()
            await rig.ticks(at: 31)
            let left = rig.storage.entries
            await rig.lands(answer)

            let storage = Held()
            storage.entries = left
            let next = Self.player(rig.server, storage)
            defer { next.stop() }
            await next.load(item: try await rig.server.fetchItemDetail(itemId: rig.id))
            await next.syncQueue.flush(targetFor: { _ in ProgressTarget(key: "adoption-window", client: rig.server) })
            #expect(rig.server.position == 2 && rig.server.writes.isEmpty, "the server holds \(rig.server.position)")
        }
    }

    /// The older waiting stand goes first; the title stops before the jump.
    @Test("a stop before the jump to an earlier place leaves nothing the queue would send")
    func aStopBeforeTheJumpBack() async throws {
        try await Self.with(.atAnOpenStart, own: 20, other: 2) { rig in
            rig.storage.entries[rig.id] = SyncQueue.PendingUpdate(currentTime: 20, duration: 120, isFinished: false,
                                                                  queuedAt: RestoreAsksFirstTests.ago(20))
            rig.model.openStandMs = RestoreAsksFirstTests.ago(20)
            rig.model.currentTime = 31
            rig.storage.holdsNextWrite = true
            let answer = Task { await rig.model.reconcileWithServer() }
            try #require(await eventually("the removal is on its way to the disk") { rig.storage.holds })
            rig.model.isPlaying = true
            rig.model.stop()
            try await TaskWait.required(rig.model.stopRound, "the stop's round")
            rig.storage.letGo()
            await answer.value
            await rig.flush()
            #expect(rig.waits == nil && rig.kept != 31, "the place that lost is still here")
            #expect(rig.server.position == 2 && rig.server.writes.isEmpty, "the server holds \(rig.server.position)")
        }
    }

    /// The earlier place lies in the first file, the player in the second.
    @Test("an earlier place that is reached only at the second try is not written over by what was heard between", arguments: Begins.allCases)
    func aMissedPlaceFurtherBack(_ begins: Begins) async throws {
        try await Self.with(begins, own: 90, other: 30) { rig in
            rig.server.namesAddresses = false
            await rig.model.reconcileWithServer()
            try #require(rig.model.currentTime == 90 && !rig.model.startSourceResolved, "the precondition: the place could not be built")
            await rig.playsOn(to: 97)
            #expect(rig.waits == nil && rig.kept != 97, "what is heard after the miss is kept for the next flush or start")
            rig.server.namesAddresses = true
            await rig.model.reconcileWithServer()
            await rig.flush()
            #expect(rig.model.currentTime == 30 && rig.model.startSourceResolved, "the title stands at \(rig.model.currentTime)")
            #expect(rig.waits == nil && rig.server.position == 30 && rig.server.writes.isEmpty, "the server holds \(rig.server.position)")
        }
    }

    /// The network returns: the app flushes before the player asks again.
    @Test("the general flush after a missed way back sends nothing over the earlier place", arguments: Begins.allCases)
    func theFlushComesFirst(_ begins: Begins) async throws {
        try await Self.with(begins, own: 90, other: 30) { rig in
            try await rig.missesTheWayBack()
            await rig.ticks(at: 97)
            await rig.flush()
            #expect(rig.server.position == 30 && rig.server.writes.isEmpty, "the flush sent \(rig.server.writes)")
            await rig.model.reconcileWithServer()
            #expect(rig.model.currentTime == 30 && rig.model.startSourceResolved, "the title stands at \(rig.model.currentTime)")
        }
    }

    @Test("the status line after a flush leaves an open start to the answer", arguments: Begins.allCases)
    func theStatusLineAsks(_ begins: Begins) async throws {
        try await Self.with(begins, own: 90, other: 30) { rig in
            try await rig.missesTheWayBack()
            rig.model.isPlaying = true
            rig.model.markConnectionLostWhilePlaying()
            try #require(rig.model.syncStatus == .offline, "the precondition: the status line says offline")
            await rig.ticks(at: 97)
            await rig.flush()
            await rig.model.updateSyncStatusFromQueue()
            #expect(rig.model.currentTime == 30 && rig.model.startSourceResolved, "the title stands at \(rig.model.currentTime)")
            #expect(rig.model.syncStatus == .synced && rig.server.writes.isEmpty, "the server took \(rig.server.writes)")
        }
    }

    /// The queue notes no sent stand of an episode, so only the moment of
    /// the entry says that the place is this device's.
    @Test("the status line after a flush does not take the sent place of an episode for another device's")
    func theFlushSentOurPlace() async throws {
        try await Self.with(.atAnOpenStart, other: 2, namespace: "abspod:") { rig in
            // The engine's clock would set its own time over the place this case
            // says was heard.
            rig.model.player = nil
            rig.model.isPlaying = true
            rig.model.markConnectionLostWhilePlaying()
            await rig.ticks(at: 50)
            await rig.flush()
            try #require(rig.server.position == 50 && rig.waits == nil, "the precondition: the flush sent the place")
            rig.model.currentTime = 58
            try #require(rig.model.syncStatus != .synced && !rig.model.startSourceResolved, "the precondition: the start is open")
            await rig.model.updateSyncStatusFromQueue()
            #expect(rig.model.currentTime == 58, "the player went back to \(rig.model.currentTime)")
            #expect(rig.server.position == 50 && rig.model.syncStatus == .synced)
        }
    }

    @Test("a jump of the person after a missed way back is their word and is written", arguments: Begins.allCases)
    func aJumpAfterTheMiss(_ begins: Begins) async throws {
        try await Self.with(begins, own: 90, other: 30) { rig in
            try await rig.missesTheWayBack()
            await rig.model.seek(to: 100)
            #expect(rig.waits == nil && rig.server.writes == [100], "the jump is not written at once: \(rig.server.writes)")
            await rig.model.reconcileWithServer()
            #expect(rig.model.currentTime == 100 && rig.server.position == 100, "the jump is lost: \(rig.model.currentTime)")
        }
    }

    /// The tick of 97 left before the answer came and fails after the miss.
    @Test("a write that fails after a missed way back leaves nothing the queue would send")
    func aFailedWriteAfterTheMiss() async throws {
        try await Self.with(.inTheMiddle, own: 90, other: 30) { rig in
            // The engine's clock would set its own time over the place this case
            // says was heard. The jump back builds a queue.
            rig.model.player = nil
            rig.server.holdsNextWrite = true
            let tick = Task { await rig.ticks(at: 97) }
            try #require(await eventually("the write is on its way") { rig.server.holdsAWrite })
            rig.server.namesAddresses = false
            await rig.model.reconcileWithServer()
            try #require(rig.model.currentTime == 97 && !rig.model.startSourceResolved, "the precondition: the place could not be built")
            rig.server.refusesWrites = true
            rig.server.letTheWriteLand()
            await tick.value
            rig.server.refusesWrites = false
            rig.server.namesAddresses = true
            await rig.flush()
            #expect(rig.waits == nil && rig.server.position == 30, "the flush sent \(rig.server.writes)")
            await rig.model.reconcileWithServer()
            #expect(rig.model.currentTime == 30 && rig.server.writes.allSatisfy { $0 == 30 }, "the title stands at \(rig.model.currentTime)")
        }
    }

    @Test("another title after a missed way back: the next start begins at the earlier place", arguments: Begins.allCases)
    func anotherTitleAfterTheMiss(_ begins: Begins) async throws {
        try await Self.with(begins, own: 90, other: 30) { rig in
            try await rig.missesTheWayBack()
            await rig.playsOn(to: 97)
            rig.model.isPlaying = true
            rig.model.stop()
            try await TaskWait.required(rig.model.stopRound, "the stop's round")
            let next = Self.player(rig.server, rig.storage)
            defer { next.stop() }
            await next.load(item: try await rig.server.fetchItemDetail(itemId: rig.id))
            await rig.flush()
            #expect(next.currentTime == 30, "the next start begins at \(next.currentTime)")
            #expect(rig.server.position == 30 && rig.server.writes.isEmpty, "\(rig.server.writes)")
        }
    }

    /// The stock of an episode travels to the other devices without a queue.
    @Test("an episode after a missed way back names the later place in no stock", arguments: Begins.allCases)
    func anEpisodeAfterTheMiss(_ begins: Begins) async throws {
        try await Self.with(begins, own: 90, other: 30, namespace: "abspod:") { rig in
            try await rig.missesTheWayBack()
            await rig.playsOn(to: 97)
            #expect(rig.kept != 97, "the stock carries the place that lost to the other device")
            await rig.model.reconcileWithServer()
            #expect(rig.model.currentTime == 30 && rig.server.writes.isEmpty, "the title stands at \(rig.model.currentTime)")
        }
    }

    /// The title plays on until its mark is through, and is paused; both
    /// come later than the tap.
    @Test("the app ends while the finished mark of an episode travels after a missed way back: the next start begins at the earlier place",
          arguments: Begins.allCases)
    func theAppEndsWhileTheMarkTravels(_ begins: Begins) async throws {
        try await Self.with(begins, own: 90, other: 30, namespace: "abspod:") { rig in
            try await rig.missesTheWayBack()
            rig.server.holdsNextWrite = true
            let mark = Task { await rig.model.toggleFinished() }
            try #require(await eventually("the mark is on its way") { rig.server.holdsAWrite })
            await rig.playsOn(to: 97)

            let storage = Held()
            storage.entries = rig.storage.entries
            let next = Self.player(rig.server, storage)
            defer { next.stop() }
            await next.load(item: try await rig.server.fetchItemDetail(itemId: rig.id))
            #expect(next.currentTime == 30, "the next start begins at \(next.currentTime)")
            rig.server.letTheWriteLand()
            _ = await mark.value
            #expect(!rig.server.writes.isEmpty && rig.server.writes.allSatisfy { $0 == 120 }, "\(rig.server.writes)")
            #expect(!rig.model.finishedMarkTravels, "nothing is kept on the device any more")
        }
    }

    @Test("while the title is still on its way to its end after the mark, the clock keeps no place")
    func theClockAfterTheMarkLanded() async throws {
        try await Self.with(.inTheMiddle, own: 90, namespace: "abspod:") { rig in
            let mark = Task { await rig.model.toggleFinished() }
            try await rig.untilItJumps()
            try #require(rig.server.writes == [120], "the precondition: the server has the mark")
            rig.model.currentTime = 97
            rig.model.saveLocalStand(rig.id)
            #expect(rig.kept != 97, "the place before the mark is the later word at the next start")
            await rig.lands(mark)
            #expect(!rig.model.finishedMarkTravels && rig.model.currentTime == 120, "the title stands at \(rig.model.currentTime)")
        }
    }

    enum Word: CaseIterable, Sendable { case finished, bookFinished }

    /// The older waiting stand goes first, and that is a write to the disk.
    @Test("a finished mark between the verdict and the jump is the person's word", arguments: Word.allCases)
    func aWordBeforeTheJump(_ word: Word) async throws {
        try await Self.with(.atAnOpenStart) { rig in
            rig.model.openStandMs = RestoreAsksFirstTests.ago(20)
            rig.storage.entries[rig.id] = SyncQueue.PendingUpdate(currentTime: 20, duration: 120, isFinished: false,
                                                                  queuedAt: RestoreAsksFirstTests.ago(20))
            rig.storage.holdsNextWrite = true
            let answer = Task { await rig.model.reconcileWithServer() }
            try #require(await eventually("the removal is on its way to the disk") { rig.storage.holds })
            switch word {
            case .finished: await rig.model.toggleFinished()
            case .bookFinished: await rig.marksTheBook()
            }
            // The door of a book writes the end and leaves the player to the
            // one that holds it.
            let stands = word == .bookFinished ? rig.model.currentTime : 120
            try #require(rig.model.currentTime == stands && stands != 45, "the precondition: the word is through")
            rig.storage.letGo()
            await answer.value
            #expect(rig.model.currentTime == stands && rig.model.startSourceResolved, "the title stands at \(rig.model.currentTime)")
            #expect(rig.server.writes.allSatisfy { $0 == 120 }, "\(rig.server.writes)")
        }
    }

    @Test("a book marked as finished after a missed way back does not go to the earlier place", arguments: Begins.allCases)
    func aBookMarkAfterTheMiss(_ begins: Begins) async throws {
        try await Self.with(begins, own: 90, other: 30) { rig in
            try await rig.missesTheWayBack()
            await rig.marksTheBook()
            #expect(rig.model.startSourceResolved && rig.server.writes == [120], "the mark did not decide: \(rig.server.writes)")
            await rig.model.reconcileWithServer()
            #expect(rig.model.currentTime == 90 && rig.server.position == 120, "the title stands at \(rig.model.currentTime)")
        }
    }

    /// The place lies in the second file, whose address cannot be named.
    @Test("a place ahead that was missed and is passed by listening does not take the player back", arguments: Begins.allCases)
    func aMissedPlaceIsPassed(_ begins: Begins) async throws {
        try await Self.with(begins, other: 70) { rig in
            rig.server.namesAddresses = false
            await rig.model.reconcileWithServer()
            try #require(rig.model.currentTime < 70 && !rig.model.startSourceResolved, "the precondition: the place could not be built")
            await rig.ticks(at: 80)
            try #require(rig.waits == 80, "the precondition: what is heard after the miss waits")
            rig.server.namesAddresses = true
            await rig.model.reconcileWithServer()
            await rig.flush()
            #expect(rig.model.currentTime == 80 && rig.model.startSourceResolved, "the title stands at \(rig.model.currentTime)")
            #expect(rig.server.position == 80, "what was heard here is lost, the server holds \(rig.server.position)")
        }
    }

    @Test("two answers on the way back with a tick between them write nothing over the earlier place", arguments: Begins.allCases)
    func twoAnswersOnTheWayBack(_ begins: Begins) async throws {
        try await Self.with(begins, own: 20, other: 2) { rig in
            let first = Task { await rig.model.reconcileWithServer() }
            try await rig.untilItJumps()
            await rig.ticks(at: 31)
            rig.server.anotherDevice(at: 2, minutesAgo: 1)
            await rig.model.reconcileWithServer()
            await rig.lands(first)
            await rig.flush()
            #expect(rig.model.currentTime == 2 && rig.model.startSourceResolved, "the title stands at \(rig.model.currentTime)")
            #expect(rig.waits == nil && rig.server.position == 2 && rig.server.writes.isEmpty, "the server holds \(rig.server.position)")
        }
    }

    @Test("a jump of the person that cannot be made does not hold the player back")
    func aRefusedJumpOfThePerson() async throws {
        try await Self.with(.inTheMiddle) { rig in
            let answer = Task { await rig.model.reconcileWithServer() }
            try await rig.untilItJumps()
            rig.server.namesAddresses = false
            await rig.model.seek(to: 90)
            await rig.lands(answer)
            #expect(rig.model.currentTime == 45 && rig.model.startSourceResolved, "the title stands at \(rig.model.currentTime)")
            #expect(rig.server.writes.isEmpty, "\(rig.server.writes)")
        }
    }

    /// The kept detail of a download takes the server's place, and that is a
    /// write to the disk.
    @Test("a tick while the kept detail of a download goes to the disk waits, also in the middle of playback")
    func aTickDuringTheKeptDetail() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("adoption-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) } // bearable, because the system clears its temporary folder
        let id = "adoption-\(UUID().uuidString)"
        let book = folder.appendingPathComponent("Downloads", isDirectory: true).appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: book, withIntermediateDirectories: true)
        // Both files of the book, or the scan takes it for an unfinished one.
        let file = book.appendingPathComponent("0.wav")
        for index in 0..<2 { try SilentAudio.wav(seconds: 60).write(to: book.appendingPathComponent("\(index).wav")) }
        let server = Server(file: file.path)
        server.itemId = id
        let database = MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path)
        let rows = try await KeyedRowStore<LibraryItemDetail>(connection: try database.connection(), table: .downloadMeta)
        _ = try await rows.apply(previous: [:], current: [id: server.detail(position: 2, lastUpdate: RestoreAsksFirstTests.ago(600))])
        let downloads = DownloadManager(documents: folder, database: database)
        await downloads.ensureScanned()
        try #require(downloads.downloadedItemIds.contains(id), "the precondition: the book is a download")

        let storage = Held()
        let model = Self.player(server, storage, downloads: downloads)
        defer { model.stop(); ListeningStore.clearBackup(id) }
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        try #require(model.startSourceResolved, "the precondition: the start is answered")
        server.anotherDevice(at: 45, minutesAgo: 5)
        let rig = Rig(server: server, storage: storage, model: model, id: id)
        let answer = Task { await model.reconcileWithServer() }
        for _ in 0..<100_000 where downloads.loadCachedDetail(forItemId: id)?.userMediaProgress?.currentTime != 45 { await Task.yield() }
        try #require(!model._testJumps && model.currentTime == 5, "the precondition: the detail is still on its way to the disk")
        await rig.ticks(at: 31)
        await answer.value
        #expect(server.writes.isEmpty && server.position == 45, "written before the jump: \(server.writes)")
        #expect(model.currentTime == 45 && rig.waits == nil, "the title stands at \(model.currentTime)")
    }

    /// The tick of 31 left before the answer came and lands during the jump.
    @Test("a write already on its way does not leave the server at the older place")
    func aWriteOnItsWayIsRepaired() async throws {
        try await Self.with(.inTheMiddle) { rig in
            rig.server.holdsNextWrite = true
            let tick = Task { await rig.ticks(at: 31) }
            try #require(await eventually("the write is on its way") { rig.server.holdsAWrite })
            let answer = Task { await rig.model.reconcileWithServer() }
            try await rig.untilItJumps()
            rig.server.letTheWriteLand()
            await rig.lands(answer)
            await tick.value
            #expect(rig.model.currentTime == 45, "the title stands at \(rig.model.currentTime)")
            #expect(rig.server.writes == [31, 45] && rig.server.position == 45, "the server holds \(rig.server.position)")
            #expect(rig.model.lastSyncedTime == 45 && rig.waits == nil)
            #expect(rig.model.pendingServerConflict == nil, "the person is asked about a place nobody chose")
        }
    }

    @Test("an answer that moves nobody closes the start at once: the next tick writes")
    func withoutAnAdoptionTheTickWrites() async throws {
        try await Self.with(.atAnOpenStart) { rig in
            rig.server.anotherDevice(at: 2, minutesAgo: 600)
            await rig.model.reconcileWithServer()
            #expect(rig.model.startSourceResolved, "the answer closed nothing")
            await rig.ticks(at: 31)
            #expect(rig.server.writes == [31] && rig.waits == nil, "\(rig.server.writes)")
        }
    }

    /// The start was answered long ago, so no play asks again by itself.
    @Test("a place that is not reached in the middle of playback is asked for again")
    func aMissedPlaceIsAskedAgain() async throws {
        try await Self.with(.inTheMiddle) { rig in
            rig.asksAgainWithAddresses()
            rig.server.anotherDevice(at: 90, minutesAgo: 1)
            rig.server.namesAddresses = false
            rig.model.isPlaying = true
            await rig.model.reconcileWithServer()
            try #require(rig.model.currentTime != 90, "the precondition: the place could not be built")
            #expect(!rig.model.startSourceResolved, "the older place may go over the server's")
            try await TaskWait.required(rig.model.reconcileRetry, "the loop of tries")
            #expect(rig.model.currentTime == 90 && rig.model.startSourceResolved, "the title stands at \(rig.model.currentTime)")
            #expect(rig.server.writes.allSatisfy { $0 >= 90 }, "\(rig.server.writes)")
        }
    }

    /// The first jump arrives last, in an engine the second one replaced.
    @Test("a second answer on the way decides alone, and is asked again when its place is not reached")
    func aSecondAnswerOnTheWay() async throws {
        try await Self.with(.inTheMiddle) { rig in
            rig.asksAgainWithAddresses()
            rig.model.isPlaying = true
            let first = Task { await rig.model.reconcileWithServer() }
            try await rig.untilItJumps()
            rig.server.anotherDevice(at: 90, minutesAgo: 1)
            rig.server.namesAddresses = false
            await rig.model.reconcileWithServer()
            try await TaskWait.required(rig.model.reconcileRetry, "the loop of tries")
            try #require(rig.model.currentTime == 90, "the precondition: the second place was reached first")
            await rig.lands(first)
            #expect(rig.model.currentTime == 90 && rig.model.startSourceResolved, "the title stands at \(rig.model.currentTime)")
            #expect(rig.server.writes.allSatisfy { $0 >= 90 }, "\(rig.server.writes)")
        }
    }
}
#endif
