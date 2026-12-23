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
@Suite(.serialized)
struct HaltStandTests {
    /// A server that can be cut off: its writes then fail like a sign-out
    /// or a dead network, and the stand goes into the queue.
    final class Server: AudioProvider {
        let file: String
        var position: Double
        var lastUpdate: Double
        var refuses = false
        var writes = 0
        init(file: String, position: Double) {
            self.file = file
            self.position = position
            self.lastUpdate = Date().timeIntervalSince1970 * 1000 - 600_000
        }
        var providerId: String { "halt" }
        var keepsMarksOnDevice: Bool { false }
        var capabilities: ProviderCapabilities { [.progressSync] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            LibraryItemDetail(
                id: itemId,
                media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: [
                    ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: file, metadata: nil),
                ]),
                userMediaProgress: MediaProgress(currentTime: position, duration: 60, progress: nil,
                                                 isFinished: false, lastUpdate: lastUpdate))
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { URL(fileURLWithPath: contentPath) }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        /// The next write waits until `release()`, so a round stays in flight.
        var holdsNextWrite = false
        private var held: CheckedContinuation<Void, Never>?
        var isHolding: Bool { held != nil }
        func release() {
            held?.resume()
            held = nil
        }
        /// A write whose task was cancelled throws once it is let go, as a
        /// request over URLSession does.
        var throwsOnCancellation = false
        /// Who waits for a write to be held, and for a position to be
        /// written: events instead of a clock.
        private var holdingWaiters: [CheckedContinuation<Void, Never>] = []
        private var positionWaiters: [(position: Double, waiter: CheckedContinuation<Void, Never>)] = []
        func untilHolding() async {
            if isHolding { return }
            await withCheckedContinuation { holdingWaiters.append($0) }
        }
        func untilPosition(_ wanted: Double) async {
            if position == wanted { return }
            await withCheckedContinuation { positionWaiters.append((wanted, $0)) }
        }
        /// Takes a write in place of this server, for a witness of a real client.
        var write: ((String, Double, Double, Bool) async throws -> Void)?
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            if let write { return try await write(itemId, currentTime, duration, isFinished) }
            if holdsNextWrite {
                holdsNextWrite = false
                await withCheckedContinuation {
                    held = $0
                    let waiting = holdingWaiters
                    holdingWaiters = []
                    waiting.forEach { $0.resume() }
                }
            }
            if throwsOnCancellation { try Task.checkCancellation() }
            if refuses { throw URLError(.notConnectedToInternet) }
            writes += 1
            position = currentTime
            let reached = positionWaiters.filter { $0.position == currentTime }
            positionWaiters.removeAll { $0.position == currentTime }
            reached.forEach { $0.waiter.resume() }
            lastUpdate = max(Date().timeIntervalSince1970 * 1000, lastUpdate + 1)
        }
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    private static func device(_ server: Server, _ id: String) async throws -> PlayerViewModel {
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        return model
    }

    private static func waitForQueued(_ id: String) async throws -> SyncQueue.PendingUpdate? {
        for _ in 0..<100 where SyncQueue.shared.pendingUpdate(itemId: id) == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        return SyncQueue.shared.pendingUpdate(itemId: id)
    }

    private static func clean(_ id: String) async {
        await SyncQueue.shared.remove(itemId: id, ifStill: SyncQueue.shared.pendingUpdate(itemId: id))
        ListeningStore.clearBackup(id)
        ListeningStore.forgetUserDeleted(id)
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

    @Test("an interruption whose write fails records the same stand on the device, and the next start writes it", .needsAudio)
    func interruptionWithoutServerThenStart() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "halt-interrupt-\(UUID().uuidString)"
        defer { Task { await Self.clean(id) } }
        let server = Server(file: file.path, position: 5)
        let first = try await Self.device(server, id)
        // The last tick, three seconds before the call came in.
        ListeningStore.record(id, position: 31, duration: 60, atMs: Date().timeIntervalSince1970 * 1000 - 3000)
        server.refuses = true
        first.isPlaying = true
        first.currentTime = 34
        first.handleInterruption(began: true, shouldResume: false)
        #expect(try await Self.waitForQueued(id)?.currentTime == 34, "the precondition: the failed write queued the stand")
        #expect(ListeningStore.backup(id)?.first == 34, "the interruption recorded its stand on the device before the write")

        server.refuses = false
        _ = try await Self.device(server, id)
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
        for _ in 0..<100 where !server.isHolding { try await Task.sleep(nanoseconds: 20_000_000) }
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

    @Test("the restored moment travels with its one flush: no write reads it from the player, a follow-up carries it", .needsTheSources)
    func theRestoredMomentIsAnArgument() throws {
        let folder = SourceTree.root.appendingPathComponent("Sources/ViewModels")
        let sync = SyncContractFenceTests.stripped(
            try String(contentsOf: folder.appendingPathComponent("PlayerViewModel+Sync.swift"), encoding: .utf8))
        let player = SyncContractFenceTests.stripped(
            try String(contentsOf: folder.appendingPathComponent("PlayerViewModel.swift"), encoding: .utf8))
        // The write reads the moment from its own parameter only.
        let perform = try #require(functionBody(of: "private func performSync(_ origin: SyncOrigin, restoredAt: Double?) async -> Bool {", in: sync))
        #expect(perform.contains("writtenAtMs: restoredAt ?? Date()"), "the write takes its moment from somewhere else")
        // One giver: the flush of a start.
        let givers = (sync + player).components(separatedBy: "restoredAt: restoredAtMs").count - 1
        #expect(givers == 1, "the restored moment is given at \(givers) places")
        #expect(player.contains("await syncProgress(.restoreFlush, restoredAt: restoredAtMs)"))
        // A flush that waits behind a running round runs with its moment.
        let entry = try #require(functionBody(of: "func syncProgress(_ origin: SyncOrigin, restoredAt: Double? = nil) async {", in: sync))
        #expect(entry.contains("syncFollowUpRestoredAt = restoredAt") && entry.contains("runRestoredAt = syncFollowUpRestoredAt"),
                "a follow-up round loses the moment of the flush it runs")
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
        #expect(server.position == 0, "the precondition: the restart wrote the beginning: \(server.position)")
        #expect(SyncQueue.shared.pendingUpdate(itemId: id) == nil,
                "the restart wrote at the restored stand's older moment and left the queued stand behind")
    }

    @Test("a rewind before the stop: the server gets the smaller, newer stand", .needsAudio)
    func rewindBeforeTheStop() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "halt-rewind-\(UUID().uuidString)"
        defer { Task { await Self.clean(id) } }
        let server = Server(file: file.path, position: 5)
        let first = try await Self.device(server, id)
        first.isPlaying = true
        first.currentTime = 40
        first.pause()
        for _ in 0..<100 where server.position != 40 { try await Task.sleep(nanoseconds: 50_000_000) }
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
        _ = try await Self.device(server, id)
        #expect(server.position == 20, "the rewound stand reached the server: \(server.position)")
    }
}
