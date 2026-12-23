// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A mark is the person's newer word about a title: a place that waited for
/// the server from before it does not go out over it, and one heard after
/// it does.
@MainActor
@Suite(.serialized, .ownStores)
struct MarkOverQueuedStandTests {
    private static func queue(_ id: String, waits place: Double, atMs: Double) async -> SyncQueue {
        let queue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
        await queue.enqueue(itemId: id, currentTime: place, duration: 600, isFinished: false, atMs: atMs)
        return queue
    }

    nonisolated enum Answer: CaseIterable, Sendable { case lands, waits, isRefused }

    @Test("a mark of a server episode takes the older place out of the queue, unless the server refuses it",
          .timeLimit(.minutes(1)), arguments: Answer.allCases, [true, false])
    func anEpisodesMark(_ answer: Answer, clockAhead: Bool) async throws {
        let server = try await PodcastServerStandIn.start(shows: ["marked"])
        defer { server.stop() }
        let provider = server.provider()
        await provider.refresh()
        let id = PodcastServerStandIn.episode(1, of: "marked")
        let item = try #require(provider.libraryItem(forEpisodeId: id), "the precondition: the episode was read")
        let queue = await Self.queue(id, waits: 300, atMs: RestoreAsksFirstTests.ago(clockAhead ? -5 : 5))
        provider.standQueue = { queue }
        if answer != .lands { server.change { $0.failing = [.write]; $0.refusal = answer == .waits ? 500 : 400 } }
        await provider.setPlayed(item, false)
        #expect((queue.pendingUpdate(itemId: id) == nil) == (answer != .isRefused))
    }

    @Test("a place heard while the mark is on its way stays queued", .timeLimit(.minutes(1)))
    func aLaterPlaceStays() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["later"])
        defer { server.stop() }
        let provider = server.provider()
        await provider.refresh()
        let id = PodcastServerStandIn.episode(1, of: "later")
        let item = try #require(provider.libraryItem(forEpisodeId: id), "the precondition: the episode was read")
        let queue = await Self.queue(id, waits: 200, atMs: RestoreAsksFirstTests.ago(5))
        provider.standQueue = { queue }
        server.server.reply { _ in
            var late = LoopbackServer.Answer.json("{}")
            late.delay = .seconds(2)
            return .answer(late)
        }
        let mark = Task { await provider.setPlayed(item, false) }
        try #require(await eventually("the mark is on its way") { server.server.requests.contains { $0.method == "PATCH" } })
        await queue.enqueue(itemId: id, currentTime: 300, duration: 600, isFinished: false)
        await mark.value
        #expect(queue.pendingUpdate(itemId: id)?.currentTime == 300)
    }
}
#endif
