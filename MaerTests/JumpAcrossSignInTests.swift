// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Another person signs in while a jump waits for the player: the title is
/// stopped, and the stock under its id is the next person's when the jump
/// goes on. It neither writes there nor takes anything away.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(3)))
struct JumpAcrossSignInTests {
    private struct Rig {
        let server: RestoreAsksFirstTests.Server
        let queue: SyncQueue
        let model: PlayerViewModel
        let id: String
        private let engine = HeldJumpPlayer()

        /// Returns with the jump on its way. Asked right after its task was
        /// made, before it runs: the jump waits until `lands`.
        func untilItJumps() async throws {
            engine.holdNextJump()
            model.player = engine
            for _ in 0..<100_000 where !model._testJumps { await Task.yield() }
            try #require(model._testJumps, "the precondition: the jump is on its way")
        }

        /// The held jump arrives, and its task goes on to its end.
        func lands(_ work: Task<Void, Never>) async {
            engine.letItLand()
            await work.value
        }

        /// What a sign-in of another person does to the title and its stock:
        /// they heard it before, up to 12.
        func anotherPersonSignsIn() {
            model.accountReplaced = true
            model.stop()
            ListeningStore.clearBackup(id)
            ListeningStore.record(id, position: 12, duration: 60, atMs: RestoreAsksFirstTests.ago(30))
        }
    }

    private static func with(position: Double, minutesAgo: Double, _ body: (Rig) async throws -> Void) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("jump-sign-in-\(UUID().uuidString).wav")
        try SilentAudio.wav(seconds: 60).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) } // bearable, because the system clears its temporary folder
        let id = "jump-sign-in-\(UUID().uuidString)"
        let server = RestoreAsksFirstTests.Server(file: file.path, id: id, position: position, minutesAgo: minutesAgo)
        let queue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.syncQueue = queue
        defer { model.stop() }
        try await body(Rig(server: server, queue: queue, model: model, id: id))
    }

    @Test("a jump in a paused title is kept for its person, never in the stock of the one who signed in while it waited",
          arguments: [true, false], [true, false])
    func aJumpOfThePersonBefore(changes: Bool, answered: Bool) async throws {
        try await Self.with(position: 5, minutesAgo: 60) { rig in
            let model = rig.model
            await model.load(item: try await rig.server.fetchItemDetail(itemId: rig.id))
            model.startSourceResolved = answered
            let jump = Task { await model.seek(to: 30) }
            try await rig.untilItJumps()
            if changes { rig.anotherPersonSignsIn() }
            await rig.lands(jump)
            #expect(ListeningStore.position(rig.id) == (changes ? 12 : 30),
                    "the stock holds \(String(describing: ListeningStore.position(rig.id)))")
            if changes {
                #expect(rig.server.writes.isEmpty && rig.queue.pendingUpdate(itemId: rig.id) == nil, "the jump went on to the next person")
            } else {
                #expect(answered ? rig.server.position == 30 : rig.queue.pendingUpdate(itemId: rig.id)?.currentTime == 30)
            }
        }
    }

    /// The title is left before the player answers: the place chosen goes to
    /// the device and to the server, or into the queue without an answer.
    @Test("a jump still waiting when its title is left is kept as the title's place, not once the title went to another person",
          arguments: [true, false], [true, false])
    func aJumpLeftWaitingIsKept(answered: Bool, changes: Bool) async throws {
        try await Self.with(position: 5, minutesAgo: 60) { rig in
            let model = rig.model
            await model.load(item: try await rig.server.fetchItemDetail(itemId: rig.id))
            model.startSourceResolved = answered
            let before = ListeningStore.position(rig.id)
            let jump = Task { await model.seek(to: 30) }
            try await rig.untilItJumps()
            if changes { model.accountReplaced = true }
            model.stop()
            #expect(ListeningStore.position(rig.id) == (changes ? before : 30), "the device holds \(String(describing: ListeningStore.position(rig.id)))")
            await rig.lands(jump)
            // may be nil: only a stop that ran has a round
            await model.stopRound?.value
            let waiting = rig.queue.pendingUpdate(itemId: rig.id)?.currentTime
            if changes {
                #expect(rig.server.writes.isEmpty && waiting == nil, "the jump went to the next person")
            } else {
                #expect(answered ? rig.server.position == 30 : waiting == 30, "server=\(rig.server.position) waiting=\(String(describing: waiting))")
            }
        }
    }

    @Test("while nobody knows who signed in, a jump in a paused title is kept on the device and sent nowhere", arguments: [true, false])
    func aJumpDuringAnOpenQuestion(answered: Bool) async throws {
        try await Self.with(position: 5, minutesAgo: 60) { rig in
            let model = rig.model
            var turn = 0
            model.musicAccount = { _ in MusicAccountSwitch.Account(turn: turn) }
            await model.load(item: try await rig.server.fetchItemDetail(itemId: rig.id))
            model.startSourceResolved = answered
            // Far above the counts of the app, which other cases raise.
            turn = 1_000_000
            try #require(model.isOfAnotherAccount && !model.isStopped, "the precondition: the title stays open")
            await model.seek(to: 30)
            #expect(ListeningStore.position(rig.id) == 30, "the jump is lost: \(String(describing: ListeningStore.position(rig.id)))")
            #expect(rig.server.writes.isEmpty && rig.queue.pendingUpdate(itemId: rig.id) == nil, "it went out for whoever signed in")
        }
    }

    /// Another title was opened meanwhile, so nobody told this player.
    @Test("a jump of a title that was let go keeps nothing once another person signed in", arguments: [true, false])
    func aJumpOfATitleLetGo(answered: Bool) async throws {
        try await Self.with(position: 5, minutesAgo: 60) { rig in
            let model = rig.model
            var turn = 0
            model.musicAccount = { _ in MusicAccountSwitch.Account(turn: turn) }
            await model.load(item: try await rig.server.fetchItemDetail(itemId: rig.id))
            model.startSourceResolved = answered
            let jump = Task { await model.seek(to: 30) }
            try await rig.untilItJumps()
            model.stop()
            turn = 1_000_000
            ListeningStore.record(rig.id, position: 12, duration: 60, atMs: RestoreAsksFirstTests.ago(30))
            await rig.lands(jump)
            #expect(ListeningStore.position(rig.id) == 12, "the stock holds \(String(describing: ListeningStore.position(rig.id)))")
        }
    }

    @Test("a place that lost against the server's goes, but nothing of the one who signed in while the player went there",
          arguments: [true, false])
    func aLostPlaceOfThePersonBefore(changes: Bool) async throws {
        try await Self.with(position: 45, minutesAgo: 5) { rig in
            let model = rig.model
            // Heard here up to 31 before the server answered, which knows a further place.
            await model.load(item: rig.server.kept, isOfflineFallback: true)
            let heardMs = RestoreAsksFirstTests.ago(1)
            ListeningStore.record(rig.id, position: 31, duration: 60, atMs: heardMs)
            model.eventSinceLoad = true
            model.ownStandMs = heardMs
            model.currentTime = 31
            try #require(!model.startSourceResolved, "the precondition: the start has no answer yet")
            let answer = Task { await model.reconcileWithServer() }
            try await rig.untilItJumps()
            if changes { rig.anotherPersonSignsIn() }
            await rig.lands(answer)
            #expect(ListeningStore.backup(rig.id)?.first == (changes ? 12 : nil),
                    "the stock holds \(String(describing: ListeningStore.backup(rig.id)))")
            #expect(model.startSourceResolved != changes, "the start counts as answered for the wrong person")
            if !changes { #expect(model.currentTime == 45, "the precondition: the further place goes on") }
        }
    }
}
#endif
