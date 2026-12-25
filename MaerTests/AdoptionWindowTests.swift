// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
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
    final class Server: AudioProvider {
        let file: String
        /// How long each of the two files is said to be.
        var fileSeconds = 60.0
        /// Whether the entry says that the title is finished.
        var isFinished = false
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
                media: LibraryItemMedia(metadata: nil, duration: 2 * fileSeconds, chapters: nil, tracks: (0..<2).map {
                    ABSAudioTrack(index: $0, startOffset: Double($0) * fileSeconds, duration: fileSeconds, contentUrl: file, metadata: nil)
                }),
                userMediaProgress: MediaProgress(currentTime: position, duration: 2 * fileSeconds, progress: nil,
                                                 isFinished: isFinished, lastUpdate: lastUpdate))
        }
        /// Whether nothing of it can be read now, while a write still goes through.
        var refusesReads = false
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            if refusesReads { throw URLError(.timedOut) }
            let answer = detail(position: position, lastUpdate: lastUpdate)
            if holdsNextAnswer {
                holdsNextAnswer = false
                await withCheckedContinuation { answerOnItsWay = $0 }
            }
            return answer
        }
        /// The next answer is given and waits on its way until the case lets
        /// it arrive.
        var holdsNextAnswer = false
        private var answerOnItsWay: CheckedContinuation<Void, Never>?
        var holdsAnAnswer: Bool { answerOnItsWay != nil }
        func letTheAnswerArrive() {
            answerOnItsWay?.resume()
            answerOnItsWay = nil
        }
        func serverProgress(itemId: String) async throws -> MediaProgress? { detail(position: position, lastUpdate: lastUpdate).userMediaProgress }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { namesAddresses ? URL(fileURLWithPath: contentPath) : nil }
        func fetchAllProgress() async throws -> [String: BookProgress] {
            if refusesReads { throw URLError(.timedOut) }
            return [itemId: BookProgress(fraction: position / (2 * fileSeconds), isFinished: isFinished, lastUpdate: lastUpdate, currentTime: position)]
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
            if holdsNextReply {
                holdsNextReply = false
                await withCheckedContinuation { onItsWay = $0 }
            }
        }
        /// The next write is taken, and its reply waits as a held write does.
        var holdsNextReply = false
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

    /// The clock what was heard is counted by.
    private final class Clock { var now = 1_000.0 }

    private struct Rig {
        let clock: Clock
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

        /// The place cannot be built now, and no later try can.
        func missesThePlace() async throws {
            let stood = model.currentTime
            server.namesAddresses = false
            await model.reconcileWithServer()
            try #require(model.currentTime == stood && !model.startSourceResolved, "the precondition: the place could not be built")
        }

        /// The title sounds for so many seconds.
        func hears(_ seconds: Int) {
            // The engine's clock would set its own time over the place.
            model.player = nil
            model.isPlaying = true
            for _ in 0..<seconds {
                clock.now += 1
                model.currentTime += 1
                model.missedPlaceSounds(to: model.currentTime)
            }
            model.isPlaying = false
        }

        /// The network goes while the title plays, and the player says so.
        func losesTheNetwork() throws {
            model.isPlaying = true
            model.markConnectionLostWhilePlaying()
            model.isPlaying = false
            try #require(model.syncStatus == .offline, "the precondition: the status line says offline")
        }

        /// The network returns: the app flushes, then the player hears of it.
        func networkReturns() async {
            server.refusesReads = false
            server.namesAddresses = true
            await flush()
            await model.updateSyncStatusFromQueue()
        }

        /// The other device's place can be reached, and is asked for.
        func asksWithAddresses() async {
            server.namesAddresses = true
            await model.reconcileWithServer()
            await flush()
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
    private static func with(_ begins: Begins, own: Double? = nil, other place: Double = 45, namespace: String = "", fileSeconds: Double = 60,
                             _ body: (Rig) async throws -> Void) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("adoption-\(UUID().uuidString).wav")
        try SilentAudio.wav(seconds: 60).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) } // bearable, because the system clears its temporary folder
        let id = "\(namespace)adoption-\(UUID().uuidString)"
        let server = Server(file: file.path)
        server.itemId = id
        server.fileSeconds = fileSeconds
        if let own { server.position = own }
        let storage = Held()
        let model = player(server, storage)
        let clock = Clock()
        model.listeningClock = { clock.now }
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
        try await body(Rig(clock: clock, server: server, storage: storage, model: model, id: id))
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
            let written = rig.model.widgetWrites
            await rig.lands(answer)
            if halt == .stop { #expect(rig.model.widgetWrites == written, "the title that was left wrote the widget") }
            #expect(rig.model.currentTime == 45, "the title stands at \(rig.model.currentTime)")
            #expect(rig.server.position == 45 && rig.server.writes.allSatisfy { $0 == 45 }, "\(rig.server.writes)")
            #expect(rig.waits != 31 && rig.kept != 31, "the place that lost is still here")
        }
    }

    /// The jump was made before the answer came, so the way waits for it.
    @Test("a jump of the person that still waits when the title is left wins over the way to another device's place", arguments: Begins.allCases)
    func aStopWhileTheWayWaitsForAJump(_ begins: Begins) async throws {
        try await Self.with(begins) { rig in
            let jump = Task { await rig.model.seek(to: 8) }
            try await rig.untilItJumps()
            await rig.model.reconcileWithServer()
            try #require(rig.model.adoptionOnTheWay?.waitsForTheJump == true, "the precondition: the way waits for the jump")
            rig.model.stop()
            #expect(rig.kept == 8, "the device keeps \(String(describing: rig.kept))")
            try await TaskWait.required(rig.model.stopRound, "the stop's round")
            #expect(rig.server.position == 8 && rig.server.writes == [8], "the server took \(rig.server.writes)")
            await rig.lands(jump)
            #expect(rig.model.currentTime == 8 && rig.server.position == 8, "the title stands at \(rig.model.currentTime)")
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

    enum Word: CaseIterable, Sendable { case startOver, finished, bookFinished }

    /// The older waiting stand goes first, and that is a write to the disk.
    @Test("a start over or a finished mark between the verdict and the jump is the person's word", arguments: Word.allCases)
    func aWordBeforeTheJump(_ word: Word) async throws {
        try await Self.with(.atAnOpenStart) { rig in
            rig.model.openStandMs = RestoreAsksFirstTests.ago(20)
            rig.storage.entries[rig.id] = SyncQueue.PendingUpdate(currentTime: 20, duration: 120, isFinished: false,
                                                                  queuedAt: RestoreAsksFirstTests.ago(20))
            rig.storage.holdsNextWrite = true
            let answer = Task { await rig.model.reconcileWithServer() }
            try #require(await eventually("the removal is on its way to the disk") { rig.storage.holds })
            switch word {
            case .startOver: await rig.model.startOver()
            case .finished: await rig.model.toggleFinished()
            case .bookFinished: await rig.marksTheBook()
            }
            // The door of a book writes the end and leaves the player to the
            // one that holds it.
            let place = word == .startOver ? 0.0 : 120
            let stands = word == .bookFinished ? rig.model.currentTime : place
            try #require(rig.model.currentTime == stands && stands != 45, "the precondition: the word is through")
            rig.storage.letGo()
            await answer.value
            #expect(rig.model.currentTime == stands && rig.model.startSourceResolved, "the title stands at \(rig.model.currentTime)")
            #expect(rig.server.writes.allSatisfy { $0 == place }, "\(rig.server.writes)")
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

    /// The title starts over at a chapter in the second file and waits for
    /// its first second; another device wrote after that.
    @Test("a tap on a chapter that cannot be built leaves the missed way back as it is")
    func aChapterThatCannotBeBuilt() async throws {
        try await Self.with(.inTheMiddle, own: 90, other: 90) { rig in
            await rig.model.startOver()
            await rig.model.startOver(at: 90)
            try #require(rig.model.startsOverUnheard && rig.model.currentTime == 90, "the precondition: the title starts over at a chapter")
            rig.server.anotherDevice(at: 30, minutesAgo: -1)
            try await rig.missesTheWayBack()
            rig.server.namesAddresses = false
            await rig.model.startOver(at: 10)
            try #require(rig.model.currentTime == 90, "the precondition: the chapter could not be built")
            #expect(!rig.model.startSourceResolved, "a tap that came to nothing decided")
            rig.server.namesAddresses = true
            await rig.model.reconcileWithServer()
            #expect(rig.model.currentTime == 30 && rig.server.writes.isEmpty, "the title stands at \(rig.model.currentTime)")
        }
    }

    enum Meanwhile: CaseIterable, Sendable { case aSecond, aJump, aJumpWithoutAnAnswer }

    @Test("a second heard or a jump while the finished mark of a title that starts over is on its way does not take the mark back",
          arguments: ["", "abspod:"], Meanwhile.allCases)
    func theMarkDecidesBeforeTheFirstSecond(namespace: String, _ meanwhile: Meanwhile) async throws {
        try await Self.with(.inTheMiddle, own: 90, other: 90, namespace: namespace) { rig in
            var told = 0
            rig.model.onStartOverHeard = { told += 1 }
            await rig.model.startOver()
            // The engine's clock would set its own time over the place this case
            // says was heard.
            rig.model.player = nil
            rig.server.holdsNextWrite = true
            let mark = Task {
                if namespace.isEmpty { await rig.marksTheBook() } else { await rig.model.toggleFinished() }
            }
            try #require(await eventually("the mark is on its way") { rig.server.holdsAWrite })
            if meanwhile == .aSecond {
                StartOverUnheardTests.hears(1, rig.model)
                rig.model.isPlaying = false
            } else {
                if meanwhile == .aJumpWithoutAnAnswer { rig.model.startSourceResolved = false }
                await rig.model.seek(to: 30)
                try #require(rig.model.currentTime == 30, "the precondition: the jump landed")
            }
            #expect(told == 0 && rig.kept != 1 && rig.kept != 30, "the start over was told over the mark")
            #expect(rig.waits == nil, "a place waits behind the mark: \(String(describing: rig.waits))")
            rig.server.letTheWriteLand()
            await mark.value
            #expect(told == 0 && !rig.model.startsOverUnheard && rig.model.isFinished, "the start over still waits behind the mark")
            #expect(rig.server.writes == [120], "\(rig.server.writes)")
        }
    }

    @Test("a play after the end ends a missed way back, and the title starts over", .needsAudio)
    func aPlayAfterTheEndEndsTheMissedWay() async throws {
        try await Self.with(.inTheMiddle, own: 90, other: 30) { rig in
            try await rig.missesTheWayBack()
            rig.model.player?.removeAllItems()
            rig.model.currentTime = 120
            rig.model.play()
            await eventually("the title starts over") { rig.model.startSourceResolved }
            #expect(rig.model.adoptionOnTheWay == nil && rig.model.currentTime < 20, "the title stands at \(rig.model.currentTime)")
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

    // MARK: A minute heard after the miss

    /// Where the other device's place lies: in the other of two files of ten
    /// minutes, whose address cannot be named.
    enum Lies: CaseIterable, Sendable {
        case behind, ahead
        var own: Double { self == .behind ? 620 : 20 }
        var other: Double { self == .behind ? 30 : 630 }
    }

    private static func withAMissedPlace(_ begins: Begins, _ lies: Lies, other: Double? = nil,
                                         _ body: (Rig) async throws -> Void) async throws {
        try await with(begins, own: lies.own, other: other ?? lies.other, fileSeconds: 600) { rig in
            try await rig.missesThePlace()
            try await body(rig)
        }
    }

    @Test("a missed place that can be reached after 59 heard seconds is gone to", arguments: Begins.allCases, Lies.allCases)
    func underAMinute(_ begins: Begins, _ lies: Lies) async throws {
        try await Self.withAMissedPlace(begins, lies) { rig in
            rig.hears(59)
            await rig.asksWithAddresses()
            #expect(rig.model.currentTime == lies.other && rig.model.startSourceResolved, "the title stands at \(rig.model.currentTime)")
            #expect(rig.server.position == lies.other && rig.server.writes.isEmpty, "the server holds \(rig.server.position)")
        }
    }

    @Test("after 61 heard seconds the title stays, the server gets the place here, and nobody is asked", arguments: Begins.allCases, Lies.allCases)
    func aMinute(_ begins: Begins, _ lies: Lies) async throws {
        try await Self.withAMissedPlace(begins, lies) { rig in
            rig.hears(61)
            await eventually("the server gets the place here") { !rig.server.writes.isEmpty }
            #expect(rig.server.position >= lies.own + 60 && rig.server.position <= lies.own + 61, "the server holds \(rig.server.position)")
            #expect(rig.model.startSourceResolved && rig.model.adoptionOnTheWay == nil, "the player still asks for the other place")
            await rig.asksWithAddresses()
            #expect(rig.model.currentTime == lies.own + 61, "the title jumped to \(rig.model.currentTime)")
            #expect(rig.server.position >= lies.own + 60 && rig.model.pendingServerConflict == nil, "the person is asked, or the server lost the place")
        }
    }

    @Test("a pause of ten minutes neither counts nor takes away what was heard", arguments: Lies.allCases)
    func aPauseBetween(_ lies: Lies) async throws {
        try await Self.withAMissedPlace(.inTheMiddle, lies) { rig in
            rig.hears(30)
            rig.model.isPlaying = true
            rig.model.pause()
            rig.clock.now += 600
            rig.hears(29)
            #expect(rig.model.missedPlace?.isOver == false, "the pause counts as heard")
            rig.hears(2)
            #expect(rig.model.missedPlace?.isOver == true, "what was heard before the pause is forgotten")
            await eventually("the server gets the place here") { rig.server.position >= lies.own + 60 && rig.server.position <= lies.own + 61 }
        }
    }

    @Test("a jump over ten minutes is not heard: the missed place is still gone to", arguments: Begins.allCases)
    func aJumpIsNotHeard(_ begins: Begins) async throws {
        try await Self.withAMissedPlace(begins, .ahead, other: 659) { rig in
            rig.hears(10)
            rig.server.namesAddresses = true
            await rig.model.seek(to: 630)
            try #require(rig.model.currentTime == 630, "the precondition: the person jumped")
            rig.hears(20)
            #expect(!rig.model.startSourceResolved, "the jump counts as heard")
            await rig.asksWithAddresses()
            #expect(rig.model.currentTime == 659 && rig.server.position == 659, "the title stands at \(rig.model.currentTime)")
        }
    }

    /// The write of the minute fails, and the place waits.
    @Test("without a network the place here waits and goes over the missed one, also after an end of the app, but not over a later entry",
          arguments: [true, false])
    func theMinuteWithoutANetwork(anotherWrote: Bool) async throws {
        try await Self.withAMissedPlace(.inTheMiddle, .ahead) { rig in
            rig.server.refusesWrites = true
            rig.hears(61)
            // The answer is through, and its flush could not write.
            try #require(await eventually("the place waits") { (rig.waits ?? 0) >= 80 && rig.model.syncStatus == .queued })
            #expect((rig.kept ?? 0) >= 80, "the device does not keep the place")
            rig.server.refusesWrites = false
            if anotherWrote {
                rig.server.anotherDevice(at: 640, minutesAgo: -1)
                await rig.flush()
                #expect(rig.server.position == 640 && rig.server.writes.isEmpty, "the server holds \(rig.server.position)")
                return
            }
            let storage = Held()
            storage.entries = rig.storage.entries
            let next = Self.player(rig.server, storage)
            defer { next.stop() }
            rig.server.namesAddresses = true
            // The flush of the start comes before the title is opened.
            await next.syncQueue.flush(targetFor: { _ in ProgressTarget(key: "adoption-window", client: rig.server) })
            #expect((80...81).contains(rig.server.position), "the server holds \(rig.server.position)")
            await next.load(item: try await rig.server.fetchItemDetail(itemId: rig.id))
            #expect((80...81).contains(next.currentTime), "the next start begins at \(next.currentTime)")
        }
    }

    /// The entry of the missed place lies five minutes ahead of this
    /// device's clock, and the place here has not landed when the app ends.
    @Test("after the minute the next start begins at the place here also where the server's clock runs ahead", arguments: [true, false])
    func theMinuteUnderAClockAhead(withNetwork: Bool) async throws {
        try await Self.with(.inTheMiddle, own: 20, other: 630, fileSeconds: 600) { rig in
            rig.server.anotherDevice(at: 630, minutesAgo: -5)
            try await rig.missesThePlace()
            // No answer comes, or the entry would be known from then on.
            rig.server.refusesReads = true
            rig.hears(61)
            try #require(await eventually("the place waits") { (rig.waits ?? 0) >= 80 })
            for _ in 0..<1_000 { await Task.yield() }
            try #require((rig.kept ?? 0) >= 80, "the precondition: the device keeps the place")
            let storage = Held()
            storage.entries = rig.storage.entries
            rig.server.refusesReads = false
            rig.server.namesAddresses = true
            let next = Self.player(rig.server, storage)
            defer { next.stop() }
            if withNetwork {
                await next.load(item: try await rig.server.fetchItemDetail(itemId: rig.id))
            } else {
                // The answer comes only after the start.
                await next.load(item: rig.server.detail(position: 20, lastUpdate: RestoreAsksFirstTests.ago(600)), isOfflineFallback: true)
                await next.reconcileWithServer()
            }
            #expect((80...81).contains(next.currentTime), "the next start stands at \(next.currentTime)")
            await next.syncQueue.flush(targetFor: { _ in ProgressTarget(key: "adoption-window", client: rig.server) })
            await eventually("the server gets the place here") { (80...81).contains(rig.server.position) }
        }
    }

    /// The last answer is as old as the miss when the minute is full.
    @Test("a place another device went on to during the minute is not written over while the server does not answer, and is gone to after")
    func aLaterEntryDuringTheMinute() async throws {
        try await Self.withAMissedPlace(.inTheMiddle, .ahead) { rig in
            rig.hears(59)
            rig.server.anotherDevice(at: 640, minutesAgo: -1)
            rig.server.refusesReads = true
            rig.hears(2)
            await eventually("the place here waits") { (rig.waits ?? 0) >= 80 }
            for _ in 0..<1_000 { await Task.yield() }
            #expect(rig.server.writes.isEmpty && rig.server.position == 640, "the server holds \(rig.server.position)")
            rig.server.refusesReads = false
            await rig.asksWithAddresses()
            #expect(rig.model.currentTime == 640 && rig.model.startSourceResolved, "the title stands at \(rig.model.currentTime)")
            #expect(rig.waits == nil && rig.server.position == 640, "the server holds \(rig.server.position)")
        }
    }

    /// The queue drops the place here behind the later one.
    @Test("a later place that made the queue drop the one here after the minute is gone to")
    func theQueueDropsThePlaceOfTheMinute() async throws {
        try await Self.withAMissedPlace(.inTheMiddle, .ahead) { rig in
            rig.hears(59)
            rig.server.anotherDevice(at: 640, minutesAgo: -1)
            rig.server.refusesReads = true
            rig.hears(2)
            try #require(await eventually("the place here waits") { (rig.waits ?? 0) >= 80 })
            for _ in 0..<1_000 { await Task.yield() }
            try rig.losesTheNetwork()
            await rig.networkReturns()
            #expect(rig.model.currentTime == 640 && rig.waits == nil, "the title stands at \(rig.model.currentTime)")
            #expect(rig.server.position == 640 && rig.server.writes.isEmpty, "the server holds \(rig.server.position)")
        }
    }

    @Test("a missed place that made the queue drop the one here before the minute is still gone to", arguments: Begins.allCases)
    func theQueueDropsBeforeTheMinute(_ begins: Begins) async throws {
        try await Self.withAMissedPlace(begins, .ahead) { rig in
            rig.hears(20)
            await rig.ticks(at: 41)
            try #require(rig.waits == 41, "the precondition: the place here waits")
            try rig.losesTheNetwork()
            await rig.networkReturns()
            #expect(rig.model.currentTime == 630 && rig.waits == nil, "the title stands at \(rig.model.currentTime)")
            #expect(rig.server.position == 630 && rig.server.writes.isEmpty, "the server holds \(rig.server.position)")
        }
    }

    /// The answer can come before the player hears of the flush.
    @Test("an episode does not go back to the place the general flush sent after the minute", arguments: [true, false])
    func theFlushSendsThePlaceOfTheMinute(asksFirst: Bool) async throws {
        try await Self.with(.inTheMiddle, own: 20, other: 630, namespace: "abspod:", fileSeconds: 600) { rig in
            try await rig.missesThePlace()
            rig.server.refusesReads = true
            rig.hears(61)
            try #require(await eventually("the place here waits") { (rig.waits ?? 0) >= 80 })
            for _ in 0..<1_000 { await Task.yield() }
            try rig.losesTheNetwork()
            rig.server.refusesReads = false
            rig.server.namesAddresses = true
            await rig.flush()
            #expect(rig.server.position == 81 && rig.waits == nil, "the server holds \(rig.server.position)")
            rig.hears(30)
            if asksFirst { await rig.model.reconcileWithServer() }
            await rig.model.updateSyncStatusFromQueue()
            await rig.model.reconcileWithServer()
            #expect(rig.model.currentTime == 111 && rig.model.syncStatus == .synced, "the title went back to \(rig.model.currentTime)")
        }
    }

    /// At an open start the place here waits and is dropped; in the middle
    /// of playback the network was gone too short for a place to wait.
    @Test("another device's further place is gone to when the network returns, not noted as our own", arguments: Begins.allCases)
    func theFurtherPlaceAfterTheNetwork(_ begins: Begins) async throws {
        try await Self.with(begins, own: 20) { rig in
            rig.model.player = nil
            if begins == .atAnOpenStart { await rig.ticks(at: 31) } else { rig.model.currentTime = 31 }
            try #require((rig.waits == 31) == (begins == .atAnOpenStart), "the precondition: what waits")
            try rig.losesTheNetwork()
            await rig.networkReturns()
            #expect(rig.model.currentTime == 45 && rig.model.syncStatus == .synced, "the title stands at \(rig.model.currentTime)")
            #expect(rig.server.position == 45 && rig.server.writes.isEmpty, "the server holds \(rig.server.position)")
        }
    }

    /// A flush the player hears nothing of, as from the page of the source.
    @Test("a place the queue sent long ago does not make a later entry of another device our own", arguments: [false, true])
    func anOldWordOfTheQueue(reloads: Bool) async throws {
        try await Self.with(.atAnOpenStart, own: 20, other: 2, fileSeconds: 600) { rig in
            // The engine's clock would set its own time over the place this case
            // says was heard.
            rig.model.player = nil
            await rig.ticks(at: 31)
            await rig.flush()
            try #require(rig.server.writes == [31] && rig.waits == nil, "the precondition: the flush sent the place")
            if reloads {
                await rig.model.load(item: try await rig.server.fetchItemDetail(itemId: rig.id))
                rig.model.player = nil
                #expect(rig.model.syncQueue.takeSent(itemId: rig.id) == nil, "the word outlives the load")
            }
            rig.server.anotherDevice(at: 640, minutesAgo: -1)
            try rig.losesTheNetwork()
            await rig.networkReturns()
            #expect(rig.model.currentTime == 640 && rig.model.syncStatus == .synced, "the title stands at \(rig.model.currentTime)")
            #expect(rig.server.position == 640 && rig.server.writes == [31], "the server took \(rig.server.writes)")
        }
    }

    /// The network returns: the player asks while the app flushes. The word
    /// of the queue can be heard before the answer arrives.
    @Test("an answer given before the queue sent the place here does not set the player back", arguments: [false, true])
    func anAnswerOlderThanTheSend(heardBefore: Bool) async throws {
        try await Self.with(.atAnOpenStart, own: 90) { rig in
            rig.model.player = nil
            await rig.ticks(at: 100)
            rig.server.holdsNextAnswer = true
            let answer = Task { await rig.model.reconcileWithServer() }
            try #require(await eventually("the answer is on its way") { rig.server.holdsAnAnswer })
            await rig.flush()
            #expect(rig.server.writes == [100] && rig.waits == nil, "the flush sent \(rig.server.writes)")
            if heardBefore { await rig.model.updateSyncStatusFromQueue() }
            rig.server.letTheAnswerArrive()
            await answer.value
            #expect(rig.model.currentTime == 100 && rig.model.startSourceResolved, "the player went back to \(rig.model.currentTime)")
            #expect(rig.server.position == 100 && rig.server.writes == [100], "the server holds \(rig.server.position)")
        }
    }

    /// The queue notes no sent stand of an episode, so only the player knows
    /// that the entry is its own.
    @Test("after the minute an episode heard on does not go back to the place its queue sent")
    func anEpisodeAfterTheMinute() async throws {
        try await Self.with(.inTheMiddle, own: 20, other: 630, namespace: "abspod:", fileSeconds: 600) { rig in
            try await rig.missesThePlace()
            rig.hears(61)
            await eventually("the server gets the place here") { rig.server.writes.count == 1 }
            await eventually("the answer is through") { rig.model.missedPlace == nil }
            rig.hears(30)
            await rig.asksWithAddresses()
            #expect(rig.model.currentTime == 111, "the title went back to \(rig.model.currentTime)")
        }
    }

    @Test("an end of the app before the minute: the next start begins at the other device's place", arguments: Begins.allCases, Lies.allCases)
    func theAppEndsBeforeTheMinute(_ begins: Begins, _ lies: Lies) async throws {
        try await Self.withAMissedPlace(begins, lies) { rig in
            rig.hears(59)
            rig.model.isPlaying = true
            rig.model.saveLocalStand(rig.id)
            rig.model.stop()
            try await TaskWait.required(rig.model.stopRound, "the stop's round")
            rig.server.namesAddresses = true
            let next = Self.player(rig.server, rig.storage)
            defer { next.stop() }
            await next.load(item: try await rig.server.fetchItemDetail(itemId: rig.id))
            await rig.flush()
            #expect(next.currentTime == lies.other, "the next start begins at \(next.currentTime)")
            #expect(rig.server.position == lies.other && rig.server.writes.isEmpty, "the server holds \(rig.server.position)")
        }
    }

    @Test("a start over after a missed place further ahead is kept with its first heard second", arguments: Begins.allCases)
    func aStartOverAfterTheMiss(_ begins: Begins) async throws {
        try await Self.withAMissedPlace(begins, .ahead) { rig in
            await rig.model.startOver()
            // The engine's clock would set its own time over the place this case
            // says was heard.
            rig.model.player = nil
            StartOverUnheardTests.hears(1, rig.model)
            rig.model.isPlaying = false
            #expect(rig.kept == 1 && !rig.model.startsOverUnheard, "the next start would not begin at the new beginning")
        }
    }

    @Test("another title forgets what was heard after a miss")
    func anotherTitleForgets() async throws {
        try await Self.withAMissedPlace(.inTheMiddle, .behind) { rig in
            rig.hears(59)
            #expect(rig.model.missedPlace?.heard == 59, "the precondition: the seconds are counted")
            rig.server.itemId = "adoption-other-\(UUID().uuidString)"
            rig.server.namesAddresses = true
            await rig.model.load(item: try await rig.server.fetchItemDetail(itemId: rig.server.itemId))
            #expect(rig.model.missedPlace == nil)
        }
    }

    @Test("a finished mark of another device is not written over by a heard minute", arguments: Begins.allCases)
    func aFinishedMarkStays(_ begins: Begins) async throws {
        try await Self.with(begins, own: 20, other: 1_200, fileSeconds: 600) { rig in
            rig.server.isFinished = true
            try await rig.missesThePlace()
            rig.hears(61)
            for _ in 0..<1_000 { await Task.yield() }
            #expect(rig.server.writes.isEmpty && !rig.model.startSourceResolved, "the server took \(rig.server.writes)")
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
        let rig = Rig(clock: Clock(), server: server, storage: storage, model: model, id: id)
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
