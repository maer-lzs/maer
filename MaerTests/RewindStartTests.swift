// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A start takes the newest stand this device knows. How near that stand
/// lies to the server's entry may decide whether it is sent and said, never
/// where the title begins: a jump back made without network lands near the
/// entry when the person returns to where the session began, and an older
/// stand this device sent before must not take its place.
@MainActor
@Suite(.serialized)
struct RewindStartTests {
    /// A stand of this device, its moment in seconds after the server's entry.
    nonisolated struct Stand: Sendable {
        let position: Double
        let after: Double
    }

    nonisolated struct Start: Sendable, CustomTestStringConvertible {
        let testDescription: String
        /// Nil where the server has no entry.
        let server: Double?
        /// Written on the device while it played or paused, not sent.
        var saved: Stand?
        /// The last one the server took from this device.
        var sent: Stand?
        var fromTheStart = false
        let begins: Double
    }

    nonisolated static let starts: [Start] = [
        // The newest place that must hold, near the entry.
        Start(testDescription: "a jump back to three seconds from the entry, after a sent stand ahead", server: 5,
              saved: Stand(position: 8, after: 120), sent: Stand(position: 40, after: 60), begins: 8),
        Start(testDescription: "a jump back to the entry itself, after a sent stand ahead", server: 5,
              saved: Stand(position: 5, after: 120), sent: Stand(position: 40, after: 60), begins: 5),
        Start(testDescription: "a jump back to the first seconds of a title the server has no entry of", server: nil,
              saved: Stand(position: 3, after: 120), sent: Stand(position: 40, after: 60), begins: 3),
        Start(testDescription: "a place three seconds from the entry, nothing sent", server: 5, saved: Stand(position: 8, after: 120), begins: 8),
        // What must keep getting through.
        Start(testDescription: "a saved stand older than the sent one", server: 5,
              saved: Stand(position: 8, after: 30), sent: Stand(position: 40, after: 60), begins: 40),
        Start(testDescription: "a jump back far from the entry", server: 5,
              saved: Stand(position: 20, after: 120), sent: Stand(position: 40, after: 60), begins: 20),
        Start(testDescription: "another device listened on since", server: 50,
              saved: Stand(position: 8, after: -60), sent: Stand(position: 40, after: -120), begins: 50),
        Start(testDescription: "an app that ended before it sent", server: 5, saved: Stand(position: 40, after: 60), begins: 40),
        Start(testDescription: "a title the server has no entry of", server: nil, sent: Stand(position: 40, after: 60), begins: 40),
        Start(testDescription: "an old detail of a downloaded title", server: 5, sent: Stand(position: 40, after: 60), begins: 40),
        Start(testDescription: "a start from the beginning", server: 5,
              saved: Stand(position: 8, after: 120), sent: Stand(position: 40, after: 60), fromTheStart: true, begins: 0),
    ]

    @Test("a start takes the newest stand this device knows, however near it lies to the server's entry", .heldTrack, .ownStores, arguments: starts)
    func theNewestStandBegins(_ start: Start) async throws {
        let id = "rewind-\(UUID().uuidString)"
        let server = CutOffServer(file: try HeldTrack.address(), position: start.server ?? 0)
        let entry = server.lastUpdate
        if start.server == nil { server.lastUpdate = 0 }
        if let sent = start.sent {
            ListeningStore.noteFlushed(id, position: sent.position, atMs: entry + sent.after * 1000)
        }
        if let saved = start.saved {
            ListeningStore.record(id, position: saved.position, duration: 60, atMs: entry + saved.after * 1000)
        }
        #expect(ListeningStore.backup(id)?.first == start.saved?.position, "the precondition: the saved stand lies on the device")
        #expect(ListeningStore.flushed(id)?.first == start.sent?.position, "the precondition: the sent stand lies on the device")
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: id), restart: start.fromTheStart)
        #expect(model.currentTime == start.begins)
    }

    // MARK: Through the whole way

    /// The queue of a witness, held in memory.
    final class Waiting: SyncQueueStorage {
        var held: [String: SyncQueue.PendingUpdate] = [:]
        func load() -> [String: SyncQueue.PendingUpdate] { held }
        func save(_ pending: [String: SyncQueue.PendingUpdate]) { held = pending }
        func awaitPendingWrites() async {}
        let startReadFailed = false
    }

    /// A device with a server, a queue of its own and the player of a book
    /// that lies on it. The server answered its start.
    private struct Device {
        let server: RestoreAsksFirstTests.Server
        let queue: SyncQueue
        let id: String

        func player() -> PlayerViewModel {
            let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            model.syncQueue = queue
            return model
        }

        func flush() async {
            await queue.flush(targetFor: { _ in ProgressTarget(key: "rewind", client: server) })
        }
    }

    /// `answered`: the server answered the start of the player, else it was
    /// out of reach from the start.
    private static func with(_ namespace: String = "", answered: Bool = true, _ body: (Device, PlayerViewModel) async throws -> Void) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "\(namespace)rewind-way-\(UUID().uuidString)"
        let server = RestoreAsksFirstTests.Server(file: file.path, id: id, position: 5, minutesAgo: 10)
        let device = Device(server: server, queue: SyncQueue(storage: Waiting(), defaults: AppStorageKeys.store), id: id)
        let model = device.player()
        server.offline = !answered
        // An answer within five seconds of the place here moves nothing, so the
        // kept answer names the server's place already, only older.
        let kept = answered ? server.detail(position: server.position, lastUpdate: RestoreAsksFirstTests.ago(600)) : server.kept
        await model.load(item: kept, isOfflineFallback: true)
        if answered {
            await model.reconcileWithServer()
            try #require(model.startSourceResolved && model.currentTime == 5, "the precondition: the server answered the start")
        }
        try await body(device, model)
        model.stop()
    }

    @Test("a jump back made in the pause without network outlives the app and reaches the server, opened again or not",
          .needsAudio, .ownStores, arguments: [true, false])
    func aJumpBackWithoutNetwork(asksAgain: Bool) async throws {
        try await Self.with { device, first in
            first.isPlaying = true
            first.currentTime = 40
            first.pause()
            try await TaskWait.required(first.pauseRound, "the pause's round")
            try #require(device.server.position == 40, "the precondition: the server took the pause")
            device.server.offline = true
            await first.seek(to: 8)
            first.stop()
            try await TaskWait.required(first.stopRound, "the stop's round")

            let later = device.player()
            await later.load(item: device.server.kept, isOfflineFallback: true)
            #expect(later.currentTime == 8, "the title begins at \(later.currentTime)")
            device.server.offline = false
            if asksAgain { await later.reconcileWithServer() } else { await device.flush() }
            #expect(device.server.position == 8, "the server holds \(device.server.position)")
            if asksAgain { #expect(later.currentTime == 8, "the answer moved the player to \(later.currentTime)") }
            later.stop()
        }
    }

    @Test("a jump back made in the pause of a start nobody answered outlives the app and reaches the server",
          .needsAudio, .ownStores, arguments: [true, false])
    func aJumpBackBeforeAnyAnswer(asksAgain: Bool) async throws {
        try await Self.with(answered: false) { device, first in
            // A play over the kept detail, then what was heard to 40.
            await first.playWithServerCheck(caller: "witness")
            first.pause()
            try await TaskWait.required(first.pauseRound, "the first pause's round")
            try #require(!first.startSourceResolved, "the precondition: the start has no answer")
            // The engine played, and its clock would set its own time over the
            // place this case says was heard. The jump back builds a queue.
            first.player = nil
            first.isPlaying = true
            first.currentTime = 40
            first.pause()
            try await TaskWait.required(first.pauseRound, "the pause's round")
            try #require(device.queue.pendingUpdate(itemId: device.id)?.currentTime == 40, "the precondition: the pause waits")
            await first.seek(to: 8)
            #expect(device.queue.pendingUpdate(itemId: device.id)?.currentTime == 8, "the older place still waits")
            first.stop()
            try await TaskWait.required(first.stopRound, "the stop's round")

            device.server.offline = false
            if !asksAgain { await device.flush() }
            let later = device.player()
            await later.load(item: asksAgain ? device.server.kept : try await device.server.fetchItemDetail(itemId: device.id),
                             isOfflineFallback: asksAgain)
            if asksAgain { await later.reconcileWithServer() }
            #expect(later.currentTime == 8, "the title stands at \(later.currentTime)")
            #expect(device.server.position == 8, "the server holds \(device.server.position)")
            later.stop()
        }
    }

    /// The answer that comes after a tap on a skip key names a place this
    /// start did not know. The person has not seen it either.
    @Test("a short jump in a start nobody answered does not go over the further place another device wrote", .needsAudio, .ownStores)
    func aShortJumpGivesWay() async throws {
        try await Self.with(answered: false) { device, _ in
            device.server.position = 45
            device.server.lastUpdate = RestoreAsksFirstTests.ago(5)
            ListeningStore.noteFlushed(device.id, position: 25, atMs: RestoreAsksFirstTests.ago(30))
            let model = device.player()
            await model.load(item: device.server.kept, isOfflineFallback: true)
            await model.playWithServerCheck(caller: "witness")
            try #require(model.isPlaying && model.currentTime >= 25 && !model.startSourceResolved,
                         "the precondition: it plays from the sent stand and nobody answered")
            await model.seek(to: 35)
            #expect(device.queue.pendingUpdate(itemId: device.id)?.currentTime == 35, "the jump would be lost with the app")
            device.server.offline = false
            await model.reconcileWithServer()
            #expect(model.currentTime >= 45, "the player stands at \(model.currentTime)")
            #expect(device.server.position >= 45 && device.server.writes.allSatisfy { $0 >= 45 }, "\(device.server.writes)")
            #expect(device.queue.pendingUpdate(itemId: device.id) == nil, "the place that lost still waits")
            model.stop()
        }
    }

    /// The restored title asks by itself, and the person taps play at once.
    @Test("two answers at once, and the first keeps the place of this device: the second does not take it away",
          .needsAudio, .ownStores, .timeLimit(.minutes(1)))
    func twoAnswersKeepTheOwnPlace() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "two-answers-\(UUID().uuidString)"
        let server = CutOffServer(file: file.path, position: 2)
        server.lastUpdate = RestoreAsksFirstTests.ago(600)
        let old = try await server.fetchItemDetail(itemId: id)
        server.position = 45
        server.lastUpdate = RestoreAsksFirstTests.ago(60)
        ListeningStore.record(id, position: 25, duration: 60, atMs: RestoreAsksFirstTests.ago(5))
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.syncQueue = SyncQueue(storage: Waiting(), defaults: AppStorageKeys.store)
        defer { model.stop() }
        await model.load(item: old, isOfflineFallback: true)
        try #require(model.currentTime == 25 && !model.startSourceResolved, "the precondition: the kept stand begins, unanswered")
        server.holdsNextWrite = true
        let first = Task { await model.askAboutHeldStart() }
        await server.untilHolding()
        await model.reconcileWithServer()
        server.release()
        await first.value
        #expect(model.currentTime == 25, "the player stands at \(model.currentTime)")
        #expect(server.position == 25, "the server holds \(server.position)")
    }

    nonisolated enum Restored: CaseIterable, Sendable { case fromTheKeptDetail, fromTheSentStand }

    /// A downloaded title stands in the mini player after a cold start, and
    /// nobody has asked the server about it yet.
    @Test("a title restored in the pause asks before its first write, and stands where another device went on",
          .needsAudio, .ownStores, arguments: Restored.allCases, [true, false])
    func aRestoredTitleAsksFirst(_ restored: Restored, jumps: Bool) async throws {
        try await Self.with(answered: false) { device, _ in
            let kept = device.server.kept
            if restored == .fromTheSentStand { ListeningStore.noteFlushed(device.id, position: 25, atMs: RestoreAsksFirstTests.ago(5)) }
            device.server.position = 45
            device.server.lastUpdate = RestoreAsksFirstTests.ago(2)
            device.server.offline = false
            let model = device.player()
            await model.load(item: kept, isOfflineFallback: true)
            try #require(model.currentTime == (restored == .fromTheSentStand ? 25 : 2), "the precondition: \(restored)")
            if jumps {
                await model.seek(to: 35)
                #expect(device.server.writes.isEmpty, "written before the server was asked: \(device.server.writes)")
            }
            await model.askAboutHeldStart()
            #expect(model.currentTime == 45, "the player stands at \(model.currentTime)")
            #expect(device.server.position == 45 && device.server.writes.isEmpty, "\(device.server.writes)")
            #expect(device.queue.pendingUpdate(itemId: device.id) == nil, "the place that lost still waits")
            model.stop()
        }
    }

    /// The same listening must not lose while the app stays open and win
    /// after it ended.
    @Test("a place that lost against another device's does not come back at the next start", .needsAudio, .ownStores,
          arguments: ["", "abspod:show:"])
    func aLostPlaceStaysLost(_ namespace: String) async throws {
        try await Self.with(namespace, answered: false) { device, first in
            device.server.position = 45
            await first.playWithServerCheck(caller: "witness")
            first.pause()
            try await TaskWait.required(first.pauseRound, "the first pause's round")
            first.isPlaying = true
            first.currentTime = 31
            first.pause()
            try await TaskWait.required(first.pauseRound, "the pause's round")
            try #require(ListeningStore.backup(device.id)?.first == 31, "the precondition: the device kept what was heard")
            device.server.offline = false
            await first.reconcileWithServer()
            try #require(first.currentTime == 45, "the precondition: the further place goes on")
            #expect((ListeningStore.backup(device.id)?.first ?? 45) == 45, "the lost place stays on the device")
            first.stop()
            try await TaskWait.required(first.stopRound, "the stop's round")

            let later = device.player()
            await later.load(item: try await device.server.fetchItemDetail(itemId: device.id))
            #expect(later.currentTime == 45, "the title begins at \(later.currentTime)")
            #expect(device.server.writes.allSatisfy { $0 >= 45 }, "\(device.server.writes)")
            later.stop()
        }
    }

    /// The app ended while it played without network: the clock kept a stand
    /// the queue does not have. The server dates the queue's by its arrival.
    @Test("a stand kept after the queued one counts though the server took the queued one later",
          .needsAudio, .ownStores, arguments: [true, false])
    func aStandKeptAfterTheQueuedOne(asksAgain: Bool) async throws {
        try await Self.with { device, _ in
            let now = Date().timeIntervalSince1970 * 1000
            await device.queue.enqueue(itemId: device.id, currentTime: 40, duration: 60, isFinished: false, atMs: now - 60_000)
            ListeningStore.record(device.id, position: 8, duration: 60, atMs: now - 30_000)
            await device.flush()
            try #require(device.server.position == 40, "the precondition: the queue went out first")
            let later = device.player()
            await later.load(item: asksAgain ? device.server.kept : try await device.server.fetchItemDetail(itemId: device.id),
                             isOfflineFallback: asksAgain)
            #expect(later.currentTime == 8, "the title begins at \(later.currentTime)")
            if asksAgain { await later.reconcileWithServer() }
            #expect(later.currentTime == 8, "the answer moved the player to \(later.currentTime)")
            #expect(device.server.position == 8, "the server holds \(device.server.position)")
            later.stop()
        }
    }

    @Test("a start at the sent stand over a kept detail takes another device's place from the answer, though the server's clock runs behind",
          .needsAudio, .ownStores)
    func theAnswerCorrectsTheSentStand() async throws {
        try await Self.with { device, _ in
            device.server.position = 50
            let kept = device.server.detail(position: 50, lastUpdate: device.server.lastUpdate)
            ListeningStore.noteFlushed(device.id, position: 20, atMs: device.server.lastUpdate + 60_000)
            let later = device.player()
            await later.load(item: kept, isOfflineFallback: true)
            try #require(later.currentTime == 20, "the precondition: the sent stand begins")
            await later.reconcileWithServer()
            #expect(later.currentTime == 50, "the other device's place is not taken: \(later.currentTime)")
            later.stop()
        }
    }

    @Test("a stand kept here is later than the entry the player has seen, though the server's clock runs ahead", .needsAudio, .ownStores)
    func aServerClockAheadHidesNoLaterStand() async throws {
        try await Self.with { device, _ in
            device.server.position = 40
            device.server.lastUpdate = Date().timeIntervalSince1970 * 1000 + 600_000
            let seen = try await device.server.fetchItemDetail(itemId: device.id)
            let first = device.player()
            await first.load(item: seen)
            device.server.offline = true
            await first.seek(to: 8)
            first.stop()
            try await TaskWait.required(first.stopRound, "the stop's round")
            let later = device.player()
            await later.load(item: seen, isOfflineFallback: true)
            #expect(later.currentTime == 8, "the title begins at \(later.currentTime)")
            later.stop()
        }
    }

    @Test("a stand of the queue that landed is this device's own: the answer does not take a later jump back for another device's older place",
          .needsAudio, .ownStores)
    func aLandedQueuedStandIsOurs() async throws {
        try await Self.with { device, model in
            device.server.offline = true
            model.isPlaying = true
            model.currentTime = 38
            model.pause()
            try await TaskWait.required(model.pauseRound, "the pause's round")
            try #require(device.queue.pendingUpdate(itemId: device.id)?.currentTime == 38, "the precondition: the pause waits")
            device.server.offline = false
            await device.flush()
            try #require(device.server.position == 38, "the precondition: the queue sent the pause")
            #expect(ListeningStore.flushed(device.id)?.first == 38, "the device does not know what it sent")

            device.server.offline = true
            await model.seek(to: 8)
            device.server.offline = false
            await model.reconcileWithServer()
            #expect(model.currentTime == 8, "the own stand came back as another device's: \(model.currentTime)")
            await device.flush()
            #expect(device.server.position == 8, "the jump back did not go out: \(device.server.position)")
        }
    }

    @Test("another device's place still goes over a stand queued before it", .needsAudio, .ownStores)
    func anotherDeviceStillWins() async throws {
        try await Self.with { device, model in
            device.server.offline = true
            model.isPlaying = true
            model.currentTime = 20
            model.pause()
            try await TaskWait.required(model.pauseRound, "the pause's round")
            device.server.offline = false
            device.server.position = 50
            device.server.lastUpdate = Date().timeIntervalSince1970 * 1000 + 1_000
            await device.flush()
            #expect(device.server.position == 50 && device.server.writes.isEmpty, "\(device.server.writes)")
            #expect(device.queue.pendingUpdate(itemId: device.id) == nil, "the older stand still waits")
        }
    }

    // MARK: What the server took

    /// The write travels while the title plays on. An episode of a server
    /// keeps its stand on the device, a book only the sent one.
    @Test("the place the server took is the one handed over, and a later stand of the device stays", .heldTrack, .ownStores,
          arguments: ["", "abspod:show:"])
    func onlyTheHandedOverPlaceCounts(_ namespace: String) async throws {
        let id = "\(namespace)travel-\(UUID().uuidString)"
        let server = CutOffServer(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        model.player = nil
        model.eventSinceLoad = true
        model.isPlaying = true
        model.currentTime = 15
        server.holdsNextWrite = true
        let round = Task { await model.syncProgress(.tick) }
        await server.untilHolding()
        model.currentTime = 45
        model.saveLocalStand(id)
        server.release()
        await round.value
        try #require(server.position == 15, "the precondition: the server took the place of the tick")
        #expect(model.lastSyncedTime == 15, "the player takes \(model.lastSyncedTime) for sent")
        #expect(ListeningStore.backup(id)?.first == 45, "the later stand of the device went")
        if namespace.isEmpty { #expect(ListeningStore.flushed(id)?.first == 15, "the device notes a place the server never got") }
        model.isPlaying = false
    }

    /// The mark is taken back while the title plays on; the server takes the
    /// place it was given.
    @Test("a finished mark taken back counts as sent the place it was set at", .needsAudio, .ownStores, .ownWidgetFiles,
          arguments: [true, false])
    func aMarkCountsThePlaceItWasSetAt(byTheBookDoor: Bool) async throws {
        try await Self.with { device, _ in
            let server = CutOffServer(file: device.server.file, position: 5)
            let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            let detail = try await server.fetchItemDetail(itemId: device.id)
            await model.load(item: detail)
            await model.reconcileWithServer()
            model.isFinished = true
            model.isPlaying = true
            model.currentTime = 20
            server.holdsNextWrite = true
            let coordinator = CoordinatorRig.make(provider: server)
            let mark = Task { @MainActor in
                if byTheBookDoor {
                    _ = await model.markWithTheBookDoor(LibraryItem(id: device.id, media: detail.media, addedAt: nil),
                                                        coordinator: coordinator, libraryViewModel: nil)
                } else {
                    await model.toggleFinished()
                }
            }
            await server.untilHolding()
            model.currentTime = 33
            server.release()
            await mark.value
            #expect(!model.isFinished, "the precondition: the mark was taken back")
            #expect(model.lastSyncedTime == (byTheBookDoor ? 20 : 19), "the player takes \(model.lastSyncedTime) for sent")
            model.isPlaying = false
            model.stop()
        }
    }

    @Test("a jump far back while a write is on its way goes out after it and asks nothing", .heldTrack, .ownStores)
    func aJumpDuringAWriteAsksNothing() async throws {
        let id = "travel-jump-\(UUID().uuidString)"
        let server = CutOffServer(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        model.player = nil
        model.duration = 1_000
        model.isPlaying = true
        model.currentTime = 500
        server.holdsNextWrite = true
        let round = Task { await model.syncProgress(.tick) }
        await server.untilHolding()
        // What a jump of the person sets.
        model.currentTime = 8
        model.suppressConflictForNextSync = true
        await model.syncProgress(.seek)
        server.release()
        await round.value
        #expect(model.pendingServerConflict == nil, "the person's own jump is asked about")
        #expect(server.position == 8, "the jump did not go out: \(server.position)")
        model.isPlaying = false
    }
}
#endif
