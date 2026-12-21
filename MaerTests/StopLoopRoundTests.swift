// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A stop during a round of the sync loop lets that round write to its end
/// and ends the loop after it; a stop while the loop sleeps ends it at once.
/// Before, the stop cancelled the loop's task with its round, the write
/// threw as a request over URLSession does, and the stop's stand waited in
/// the queue for the next start.
@MainActor
@Suite(.serialized)
struct StopLoopRoundTests {
    private static func device(_ server: HaltStandTests.Server, _ id: String) async throws -> PlayerViewModel {
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        return model
    }

    private static func clean(_ id: String) async {
        await SyncQueue.shared.remove(itemId: id, ifStill: SyncQueue.shared.pendingUpdate(itemId: id))
        ListeningStore.clearBackup(id)
        ListeningStore.forgetUserDeleted(id)
    }

    /// A model whose loop is in its own round, holding the write of 20.
    private static func roundInFlight(_ server: HaltStandTests.Server, _ id: String) async throws -> (PlayerViewModel, Task<Void, Never>) {
        server.throwsOnCancellation = true
        let model = try await device(server, id)
        // The witness sets the stand by hand; the loaded player's time
        // observer would write its own place back between two ticks
        // (measured: 20 became 5 after the first tick once the audio was
        // ready, so the round stayed below the threshold).
        model.player = nil
        model.syncTickSeconds = 0.01
        model.isPlaying = true
        model.currentTime = 20
        server.holdsNextWrite = true
        model.startSyncTimer()
        let loop = try #require(model.syncTask, "the precondition: the loop runs")
        _ = await TaskWait.ends(Task { await server.untilHolding() }, within: 2)
        try #require(server.isHolding, "the precondition: a round of the loop is in flight")
        return (model, loop)
    }

    @Test("a stop during a round of the loop: the round writes to its end, the server holds the stop's stand, the loop ends after it", .needsAudio)
    func theRoundOfTheLoopWritesToItsEnd() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "stop-loop-round-\(UUID().uuidString)"
        defer { Task { await Self.clean(id) } }
        let server = HaltStandTests.Server(file: file.path, position: 5)
        let (model, loop) = try await Self.roundInFlight(server, id)
        model.currentTime = 40
        model.stop(caller: "a stop during the loop's round")
        server.release()
        try await TaskWait.required(model.stopRound, "the stop's round")
        // The loop's task has ended: no round of it comes after the stop.
        let ended = await TaskWait.ends(loop, within: 2)
        #expect(ended, "the loop went on after the stop's round")
        #expect(server.position == 40, "the stop's stand is not on the server: \(server.position), queued \(String(describing: SyncQueue.shared.pendingUpdate(itemId: id)?.currentTime))")
        loop.cancel()
    }

    @Test("a stop while the loop sleeps ends it at once, also while a round of the pause is in flight", .needsAudio)
    func aSleepingLoopEndsAtOnce() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "stop-loop-sleep-\(UUID().uuidString)"
        defer { Task { await Self.clean(id) } }
        let server = HaltStandTests.Server(file: file.path, position: 5)
        let model = try await Self.device(server, id)
        // The loop sleeps its ten seconds: no round of its own comes.
        model.startSyncTimer()
        let quiet = try #require(model.syncTask, "the precondition: the loop runs")
        model.stop(caller: "a stop while the loop sleeps")
        #expect(await TaskWait.ends(quiet, within: 1), "a sleeping loop outlived the stop")

        // Again, with a round of the pause in flight in a task of its own;
        // the round reads no mark of the stop, so the stopped model serves.
        model.isPlaying = true
        model.currentTime = 20
        model.startSyncTimer()
        let sleeping = try #require(model.syncTask, "the precondition: the loop runs again")
        server.holdsNextWrite = true
        let pause = Task { await model.syncProgress(.pause) }
        _ = await TaskWait.ends(Task { await server.untilHolding() }, within: 2)
        try #require(server.isHolding, "the precondition: the pause's round is in flight")
        model.stop(caller: "a stop during the pause's round")
        let ended = await TaskWait.ends(sleeping, within: 1)
        server.release()
        await pause.value
        #expect(ended, "the sleeping loop waited for the pause's round, which is not its own")
    }

    @Test("a stop during a round of the loop and a start right after: the old loop ends, the new one runs its rounds", .needsAudio)
    func aRestartLeavesOneLoop() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "stop-loop-restart-\(UUID().uuidString)"
        defer { Task { await Self.clean(id) } }
        let server = HaltStandTests.Server(file: file.path, position: 5)
        let (model, old) = try await Self.roundInFlight(server, id)
        model.currentTime = 40
        model.stop(caller: "a stop before a start")
        model.isPlaying = true
        model.startSyncTimer()
        let new = try #require(model.syncTask, "the precondition: the new loop runs")
        server.release()
        #expect(await TaskWait.ends(old, within: 2), "the old loop went on beside the new one")
        // The new loop still runs: its round writes the next stand.
        model.currentTime = 60
        let wrote = await TaskWait.ends(Task { await server.untilPosition(60) }, within: 2)
        #expect(wrote && server.position == 60, "the new loop wrote no round: \(server.position)")
        new.cancel()
    }

    @Test("only the witnesses shorten the tick of the sync loop", .needsTheSources)
    func onlyTheWitnessesShortenTheTick() throws {
        var setters: [String] = []
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let text = SyncContractFenceTests.stripped(try SourceTree.text(file))
            for (index, line) in text.components(separatedBy: "\n").enumerated()
            where line.range(of: #"syncTickSeconds\s*=[^=]"#, options: .regularExpression) != nil
                && !line.contains("var syncTickSeconds") {
                setters.append("\(file.lastPathComponent):\(index + 1)")
            }
        }
        #expect(setters.isEmpty, "the app sets the tick of the sync loop: \(setters)")
    }
}
#endif
