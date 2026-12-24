// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
@testable import Maer

/// The stand of a hold is one value: the device records it before the
/// server write is tried, and the flush of the next start retires a queued
/// stand only when that stand is not newer.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct HaltStandTests {
    private static func device(_ server: Server, _ id: String) async throws -> PlayerViewModel {
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        return model
    }

    private static func waitForQueued(_ id: String) async throws -> SyncQueue.PendingUpdate? {
        await eventually("a stand is queued") { SyncQueue.shared.pendingUpdate(itemId: id) != nil }
        return SyncQueue.shared.pendingUpdate(itemId: id)
    }

    private static func clean(_ id: String) async {
        await SyncQueue.shared.remove(itemId: id, ifStill: SyncQueue.shared.pendingUpdate(itemId: id))
    }

    @Test("the rule: a write retires a queued stand only when that stand is not newer")
    func rule() {
        #expect(SyncRules.writeRetiresQueued(queuedAtMs: 1000, queuedTime: 134, writtenAtMs: 2000, writtenTime: 140),
                "an older queued stand goes")
        #expect(!SyncRules.writeRetiresQueued(queuedAtMs: 3000, queuedTime: 134, writtenAtMs: 2000, writtenTime: 131),
                "a newer queued stand stays")
        #expect(!SyncRules.writeRetiresQueued(queuedAtMs: 3000, queuedTime: 50, writtenAtMs: 2000, writtenTime: 131),
                "newer by time, not by position: a rewind stays")
        #expect(SyncRules.writeRetiresQueued(queuedAtMs: 3000, queuedTime: 134, writtenAtMs: 2000, writtenTime: 134),
                "the same stand queued a moment later is the one written")
        #expect(SyncRules.writeRetiresQueued(queuedAtMs: nil, queuedTime: 1, writtenAtMs: 0, writtenTime: 99),
                "an entry without its moment goes")
    }

    @Test("a stop whose write fails records the same stand on the device, and the next start writes it", .needsAudio)
    func stopWithoutServerThenSignInAgain() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "halt-stop-\(UUID().uuidString)"
        defer { Task { await Self.clean(id) } }
        let server = Server(file: file.path, position: 5)
        let first = try await Self.device(server, id)
        // The last tick, three seconds before the stop.
        ListeningStore.record(id, position: 31, duration: 60, atMs: Date().timeIntervalSince1970 * 1000 - 3000)
        server.refuses = true
        first.isPlaying = true
        first.currentTime = 34
        first.stop(caller: "its server signed out")
        let queued = try await Self.waitForQueued(id)
        #expect(queued?.currentTime == 34, "the precondition: the failed write queued the stand")
        #expect(ListeningStore.backup(id)?.first == 34, "the stop recorded its stand on the device before the write")

        server.refuses = false
        _ = try await Self.device(server, id)
        #expect(server.position == 34, "the next start wrote the stand of the stop, not the last tick: \(server.position)")
        #expect(SyncQueue.shared.pendingUpdate(itemId: id) == nil, "the same stand written retires the queued one")
    }

    @Test("the flush of a restored older stand keeps a newer queued one", .needsAudio)
    func restoreKeepsANewerQueuedStand() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "halt-keep-\(UUID().uuidString)"
        defer { Task { await Self.clean(id) } }
        let server = Server(file: file.path, position: 5)
        let now = Date().timeIntervalSince1970 * 1000
        ListeningStore.record(id, position: 31, duration: 60, atMs: now - 3000)
        await SyncQueue.shared.enqueue(itemId: id, currentTime: 34, duration: 60, isFinished: false)
        _ = try await Self.device(server, id)
        #expect(server.position == 31, "the precondition: the start flushed its restored stand")
        #expect(SyncQueue.shared.pendingUpdate(itemId: id)?.currentTime == 34, "the newer queued stand was retired by an older write")
    }

    @Test("an interruption whose write fails records the same stand on the device, and the next start writes it", .heldTrack, .needsAudio)
    func interruptionWithoutServerThenStart() async throws {
        let id = "halt-interrupt-\(UUID().uuidString)"
        defer { Task { await Self.clean(id) } }
        // Held: a tick of a real file writes its own place over the one set here.
        let server = Server(file: try HeldTrack.address(), position: 5)
        let first = try await Self.device(server, id)
        defer { first.stop() }
        // The last tick, three seconds before the call came in.
        ListeningStore.record(id, position: 31, duration: 60, atMs: Date().timeIntervalSince1970 * 1000 - 3000)
        server.refuses = true
        first.isPlaying = true
        first.currentTime = 34
        first.handleInterruption(began: true, shouldResume: false)
        #expect(try await Self.waitForQueued(id)?.currentTime == 34, "the precondition: the failed write queued the stand")
        #expect(ListeningStore.backup(id)?.first == 34, "the interruption recorded its stand on the device before the write")

        server.refuses = false
        let next = try await Self.device(server, id)
        defer { next.stop() }
        #expect(server.position == 34, "the next start wrote the stand of the interruption, not the last tick: \(server.position)")
    }

    @Test("a restored flush that waits behind a running round writes at its own moment and keeps a newer queued stand", .needsAudio)
    func aWaitingFlushKeepsItsMoment() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let first = "halt-first-\(UUID().uuidString)", second = "halt-second-\(UUID().uuidString)"
        defer { Task { await Self.clean(first); await Self.clean(second) } }
        let server = Server(file: file.path, position: 5)
        let model = try await Self.device(server, first)
        // A pause of the first title, whose write hangs: a round in flight.
        model.isPlaying = true
        model.currentTime = 20
        server.holdsNextWrite = true
        let pausing = Task { await model.syncProgress(.pause) }
        await eventually("the pause's write is on its way") { server.isHolding }
        try #require(server.isHolding, "the precondition: the pause's write is in flight")
        // The second title starts over a restored older stand while a newer
        // one waits in the queue: its flush becomes the round's follow-up.
        let now = Date().timeIntervalSince1970 * 1000
        ListeningStore.record(second, position: 31, duration: 60, atMs: now - 3000)
        await SyncQueue.shared.enqueue(itemId: second, currentTime: 34, duration: 60, isFinished: false)
        try #require(SyncQueue.shared.pendingUpdate(itemId: second) != nil, "the precondition: a stand is queued")
        await model.load(item: try await server.fetchItemDetail(itemId: second))
        server.release()
        await pausing.value
        #expect(server.position == 31, "the follow-up did not flush the restored stand: \(server.position)")
        #expect(SyncQueue.shared.pendingUpdate(itemId: second)?.currentTime == 34,
                "the follow-up wrote at the moment now and retired the newer queued stand")
    }

    @Test("a restart over a restored local stand writes at the moment now and retires a newer queued stand", .needsAudio)
    func restartRetiresTheQueuedStand() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "halt-restart-\(UUID().uuidString)"
        defer { Task { await Self.clean(id) } }
        let server = Server(file: file.path, position: 5)
        // The local stand from three seconds ago, newer than the server's,
        // and a stand queued after it.
        ListeningStore.record(id, position: 31, duration: 60, atMs: Date().timeIntervalSince1970 * 1000 - 3000)
        await SyncQueue.shared.enqueue(itemId: id, currentTime: 34, duration: 60, isFinished: false)
        #expect(SyncQueue.shared.pendingUpdate(itemId: id) != nil, "the precondition: a stand is queued")
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id), restart: true)
        StartOverUnheardTests.hears(1, model)
        await eventually("the restart wrote its first second") { server.position == 1 }
        await eventually("the queued stand went") { SyncQueue.shared.pendingUpdate(itemId: id) == nil }
        #expect(SyncQueue.shared.pendingUpdate(itemId: id) == nil,
                "the restart wrote at the restored stand's older moment and left the queued stand behind")
    }

    @Test("a rewind before the stop: the server gets the smaller, newer stand", .heldTrack, .needsAudio)
    func rewindBeforeTheStop() async throws {
        let id = "halt-rewind-\(UUID().uuidString)"
        defer { Task { await Self.clean(id) } }
        // Held: a tick of a real file writes its own place over the one set here.
        let server = Server(file: try HeldTrack.address(), position: 5)
        let first = try await Self.device(server, id)
        defer { first.stop() }
        first.isPlaying = true
        first.currentTime = 40
        first.pause()
        await eventually("the pause wrote its stand") { server.position == 40 }
        #expect(server.position == 40, "the precondition: the pause wrote 40")
        // The pause's round has ended, and the clock has passed the pause's
        // moment, so the stop's stand is newer by its moment
        // (`SyncRules.writeRetiresQueued`), not by a larger position.
        // may be nil: the precondition above polled the pause's write.
        await first.pauseRound?.value
        let pausedAt = ListeningStore.mark(id)?.updatedAtMs ?? 0
        while Date().timeIntervalSince1970 * 1000 <= pausedAt { await Task.yield() }
        server.refuses = true
        first.isPlaying = true
        first.currentTime = 20
        first.stop(caller: "its server signed out")
        #expect(try await Self.waitForQueued(id)?.currentTime == 20, "the precondition: the failed write queued 20")

        server.refuses = false
        let next = try await Self.device(server, id)
        defer { next.stop() }
        #expect(server.position == 20, "the rewound stand reached the server: \(server.position)")
    }
}
