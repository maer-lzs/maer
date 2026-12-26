// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A stand restored from this device keeps the moment it was heard at. When
/// its write fails it waits in the queue, but not over a word about the title
/// that is later than it. A place heard now is the later word whatever waits.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct RestoredStandInQueueTests {
    private static func ago(_ minutes: Double) -> Double { Date().timeIntervalSince1970 * 1000 - minutes * 60_000 }

    /// A loaded title that does not play, over a server that refuses each
    /// write once it is let go.
    @MainActor private struct Rig {
        let id = "li_restored-\(UUID().uuidString)"
        let server: CutOffServer
        let queue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
        let model: PlayerViewModel

        init() async throws {
            server = CutOffServer(file: try HeldTrack.address(), position: 5)
            model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            model.syncQueue = queue
            await model.load(item: try await server.fetchItemDetail(itemId: id))
            // The place without its engine: nothing here ever plays.
            model.player = nil
            await model.reconcileWithServer()
        }

        /// What waits for the title, put there by another way than the player.
        func waits(at place: Double, finished: Bool, atMs: Double) async {
            await queue.enqueue(itemId: id, currentTime: place, duration: 60, isFinished: finished,
                                account: queue.stamp(of: id), atMs: atMs)
        }

        /// The write `round` makes fails, and `meanwhile` happens before it does.
        func fails(_ round: @escaping @MainActor () async -> Void, meanwhile: () async -> Void) async {
            server.holdsNextWrite = true
            let running = Task { await round() }
            await server.untilHolding()
            await meanwhile()
            server.refuses = true
            server.release()
            await running.value
        }

        func end() async {
            model.stop()
            // may be nil: a stop of a silent player keeps no round, and nothing is asked of it here
            await model.stopRound?.value
            ListeningStore.clearBackup(id)
        }
    }

    @Test("a mark set while a restored stand is on its way stays in the queue when that write fails, also one ahead of the clock here",
          .heldTrack, .timeLimit(.minutes(1)), arguments: [0.0, -60])
    func aLaterMarkStays(minutesAgo: Double) async throws {
        let rig = try await Rig()
        rig.model.currentTime = 30
        let markedAt = Self.ago(minutesAgo)
        await rig.fails({ await rig.model.flushRestoredStand(Self.ago(5)) }, meanwhile: {
            await rig.waits(at: 60, finished: true, atMs: markedAt)
        })
        let waiting = rig.queue.pendingUpdate(itemId: rig.id)
        #expect(waiting?.isFinished == true && waiting?.currentTime == 60 && waiting?.queuedAt == markedAt,
                "the older stand took the place of the mark: \(String(describing: waiting?.currentTime))")
        await rig.end()
    }

    @Test("a restored stand whose write fails goes over an older one that waits, and keeps its own moment", .heldTrack, .timeLimit(.minutes(1)))
    func anOlderStandGivesWay() async throws {
        let rig = try await Rig()
        rig.model.currentTime = 30
        let heardAt = Self.ago(5)
        await rig.fails({ await rig.model.flushRestoredStand(heardAt) }, meanwhile: {
            await rig.waits(at: 12, finished: false, atMs: Self.ago(8))
        })
        let waiting = rig.queue.pendingUpdate(itemId: rig.id)
        #expect(waiting?.currentTime == 30 && waiting?.queuedAt == heardAt)
        await rig.end()
    }

    @Test("a place heard after a mark goes over it when its write fails, also where the mark is ahead of the clock here",
          .heldTrack, .timeLimit(.minutes(1)), arguments: [1.0, -60])
    func aPlaceHeardNowIsNeverRefused(minutesAgo: Double) async throws {
        let rig = try await Rig()
        await rig.waits(at: 60, finished: true, atMs: Self.ago(minutesAgo))
        rig.model.isPlaying = true
        rig.model.currentTime = 40
        await rig.fails({ await rig.model.syncProgress(.pause) }, meanwhile: {})
        rig.model.isPlaying = false
        let waiting = rig.queue.pendingUpdate(itemId: rig.id)
        #expect(waiting?.currentTime == 40 && waiting?.isFinished == false, "a place really heard was refused")
        await rig.end()
    }
}
#endif
