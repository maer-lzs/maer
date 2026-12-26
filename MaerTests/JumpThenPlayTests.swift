// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A jump in a paused title and play right after it: the server is asked
/// while the place of the jump is still on its way there. Its answer names
/// the place from before, and is read after the write landed. It is no other
/// device's word, and the player stays where the person went.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(1)))
struct JumpThenPlayTests {
    /// Whose place the server holds when it is asked.
    nonisolated enum Before: CaseIterable, Sendable { case ownPause, anotherDevice }

    private struct Stage {
        let server: DeviceSwitchTests.Server
        let model: PlayerViewModel
        let press: Task<Void, Never>
        let jump: Task<Void, Never>

        /// The old answer arrives, and everything it starts ends.
        @MainActor func answers() async {
            server.letAnswersGo()
            await press.value
            await jump.value
            await model.waitForTheRunningWrite()
        }
    }

    /// Paused at 100, jumped to 300 and pressed play: the old answer is held,
    /// and the write of the jump has landed.
    private static func landedBeforeTheAnswer(isMusic: Bool, _ before: Before) async throws -> Stage {
        let server = DeviceSwitchTests.Server(file: try HeldTrack.address(), duration: 3_600, position: 5)
        server.isMusic = isMusic
        server.itemId = "jump-play-\(UUID().uuidString)"
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: server.itemId))
        await model.reconcileWithServer()
        try #require(model.startSourceResolved, "the precondition: the server answered the load")
        // An engine that holds no jump: each lands at once.
        model.player = HeldJumpPlayer()
        model.currentTime = 100
        model.isPlaying = true
        model.pause()
        await eventually("the pause wrote its place") { server.writes == [100] }
        await model.waitForTheRunningWrite()
        if before == .anotherDevice { (server.position, server.lastUpdate) = (900, server.lastUpdate + 1_000) }
        server.holdsWrites = true
        let jump = Task { await model.seek(to: 300) }
        await eventually("the write of the jump is on its way") { !server.heldWrites.isEmpty }
        server.holdsAnswers = true
        let asked = server.reads
        let press = Task { await model.playWithServerCheck(caller: "witness") }
        await eventually("the server is asked") { server.reads > asked }
        server.letWritesGo()
        // A book server is asked for the moment of the write next; that
        // answer waits behind the old one.
        await eventually("the write of the jump landed") { model.lastSyncedTime == 300 }
        try #require(server.writes == [100, 300], "the precondition: the jump landed first")
        return Stage(server: server, model: model, press: press, jump: jump)
    }

    @Test("an answer from before the own write moves nothing, at a music server and at a book server", .heldTrack, arguments: [true, false], Before.allCases)
    func theOldAnswer(isMusic: Bool, before: Before) async throws {
        let stage = try await Self.landedBeforeTheAnswer(isMusic: isMusic, before)
        defer { stage.model.stop() }
        await stage.answers()
        #expect(stage.model.currentTime == 300, "the player went back to \(stage.model.currentTime)")
    }

    @Test("a jump nobody answered goes over the older place that waits, at a music server and at a book server", .heldTrack, arguments: [true, false])
    func theWaitingPlace(isMusic: Bool) async throws {
        let server = DeviceSwitchTests.Server(file: try HeldTrack.address(), duration: 3_600, position: 5)
        server.isMusic = isMusic
        server.itemId = "jump-wait-\(UUID().uuidString)"
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: server.itemId))
        defer { model.stop() }
        model.player = HeldJumpPlayer()
        model.startSourceResolved = false
        await model.syncQueue.enqueue(itemId: server.itemId, currentTime: 100, duration: 3_600, isFinished: false,
                                      account: model.syncQueue.stamp(of: server.itemId), atMs: RestoreAsksFirstTests.ago(5))
        await model.seek(to: 300)
        #expect(model.syncQueue.pendingUpdate(itemId: server.itemId)?.currentTime == 300, "the older place is the one that waits")
        await model.syncQueue.remove(itemId: server.itemId, ifStill: model.syncQueue.pendingUpdate(itemId: server.itemId))
    }

    @Test("a place another device writes after the own one still counts", .heldTrack, arguments: [true, false])
    func aLaterPlace(isMusic: Bool) async throws {
        let stage = try await Self.landedBeforeTheAnswer(isMusic: isMusic, .ownPause)
        defer { stage.model.stop() }
        (stage.server.position, stage.server.lastUpdate) = (900, stage.server.lastUpdate + 60_000)
        await stage.answers()
        // The answer that was held names the old place; the next question
        // brings the later one.
        await stage.model.reconcileWithServer()
        #expect(stage.model.currentTime == 900, "the later place is lost, the player stands at \(stage.model.currentTime)")
    }
}
#endif
