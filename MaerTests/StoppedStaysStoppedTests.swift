// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Combine
@testable import Maer

/// A stopped model stays stopped: no player, no claim, no "plays", whatever
/// task comes back after an await. A check before play that was still
/// waiting when the next title opened started the old title beside it.
@MainActor
struct StoppedStaysStoppedTests {
    /// A model that loaded a title from a server that answers its stand.
    private static func loaded(_ file: URL) async throws -> PlayerViewModel {
        let server = ResumeStandTests.SharedServer(file: file.path, position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: "stopped-\(UUID().uuidString)"))
        #expect(model.player != nil, "the precondition: the load built a player")
        return model
    }

    @Test("after stop() isPlaying is false and the model is stopped", .needsAudio)
    func afterStopNothingPlays() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = try await Self.loaded(file)
        model.isPlaying = true
        model.stop()
        #expect(!model.isPlaying, "a stopped model still says it plays")
        #expect(model.isStopped)
        #expect(model.player == nil)
    }

    @Test("the check before the start that comes back after the stop starts nothing", .needsAudio)
    func theCheckBeforePlayStartsNothingOnAStoppedModel() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = try await Self.loaded(file)
        var starts = 0
        let counted = model.playbackStarts.sink { starts += 1 }
        defer { counted.cancel() }
        // The check begins and runs to its first wait; the model is stopped
        // while it waits. (`async let` on the main actor began only at its
        // await, after the stop: a question only at the entrance of the
        // check passed it too.)
        let check = Task { await model.playWithServerCheck(caller: "remote play") }
        // One turn of the main actor: the check runs to its first wait
        // (the reconcile it starts comes after this test's next step).
        await Task.yield()
        model.stop()
        await check.value
        #expect(!model.isPlaying, "the stopped model says it plays")
        #expect(model.player == nil, "the stopped model built a player")
        #expect(model.playbackStartedAtMs == 0, "the stopped model claimed its title")
        #expect(starts == 0, "the stopped model counted a start")
    }

    @Test("a pause while the check before the start waits wins: nothing starts", .needsAudio)
    func aPauseDuringTheCheckWins() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = try await Self.loaded(file)
        var starts = 0
        let counted = model.playbackStarts.sink { starts += 1 }
        defer { counted.cancel() }
        let check = Task { await model.playWithServerCheck(caller: "remote play") }
        // One turn of the main actor: the check runs to its first wait
        // (the reconcile it starts comes after this test's next step).
        await Task.yield()
        model.pause(caller: "the person")
        await check.value
        #expect(!model.isPlaying, "the start played over the pause")
        #expect(starts == 0, "the start counted a play after the pause")
        #expect(!model.isStopped, "a pause is no stop")
    }

    @Test("a load that built no player starts nothing: no plays, no claim, no counted start")
    func aFailedLoadStartsNothing() {
        let model = PlayerViewModel(provider: MockProvider(), stats: OwnStats.make())
        var starts = 0
        let counted = model.playbackStarts.sink { starts += 1 }
        defer { counted.cancel() }
        #expect(model.player == nil, "the precondition: no player was built")
        model.play(caller: "remote play")
        #expect(!model.isPlaying, "a title that did not load says it plays")
        #expect(model.playbackStartedAtMs == 0, "a title that did not load claimed")
        #expect(starts == 0, "a title that did not load counted a start")
    }

    @Test("the window: title, player and holds; every change breaks it")
    func theWaitWindowRule() {
        let model = PlayerViewModel(provider: MockProvider(), stats: OwnStats.make())
        let before = WaitWindow(itemId: "a", player: ObjectIdentifier(model), holds: 2)
        #expect(WaitWindow.stillStands(before, before))
        #expect(!WaitWindow.stillStands(before, WaitWindow(itemId: "b", player: ObjectIdentifier(model), holds: 2)))
        #expect(!WaitWindow.stillStands(before, WaitWindow(itemId: "a", player: nil, holds: 2)))
        #expect(!WaitWindow.stillStands(before, WaitWindow(itemId: "a", player: ObjectIdentifier(model), holds: 3)))
    }

    @Test("a player is held since the mark when it has more holds; fewer belong to another player at the same address")
    func holdsOnlyGrow() {
        let model = PlayerViewModel(provider: MockProvider(), stats: OwnStats.make())
        let other = PlayerViewModel(provider: MockProvider(), stats: OwnStats.make())
        func window(_ player: PlayerViewModel, _ holds: Int) -> WaitWindow {
            WaitWindow(itemId: "a", player: ObjectIdentifier(player), holds: holds)
        }
        let mark = window(model, 2)
        #expect(!WaitWindow.held(since: mark, now: window(model, 2)))
        #expect(WaitWindow.held(since: mark, now: window(model, 3)))
        #expect(!WaitWindow.held(since: mark, now: window(model, 0)), "a new player counts as paused")
        #expect(!WaitWindow.held(since: mark, now: window(other, 0)))
        #expect(WaitWindow.held(since: mark, now: window(other, 1)))
        #expect(!WaitWindow.held(since: nil, now: window(model, 0)))
    }

    @Test("the limit before the start is hard: a reconcile that answers late holds the start no longer than the limit")
    func theLimitBeforeTheStartIsHard() async {
        let slow = Task { _ = try? await Task.sleep(for: .seconds(5)) }
        let started = ContinuousClock.now
        await WaitLimit.wait(for: slow, atMost: .milliseconds(300))
        let waited = ContinuousClock.now - started
        #expect(waited < .seconds(2), "the wait followed the slow task: \(waited)")
        #expect(waited >= .milliseconds(250), "the wait did not wait: \(waited)")
        #expect(!slow.isCancelled, "the wait cancelled the task, which runs on")
        slow.cancel()
        let quick = Task { }
        let quickStarted = ContinuousClock.now
        await WaitLimit.wait(for: quick, atMost: .seconds(5))
        #expect(ContinuousClock.now - quickStarted < .seconds(2), "a task that ended was waited out to the limit")
        #expect(PlayerViewModel.reconcileWaitLimit == .milliseconds(1500))
    }

    @Test("a seek on a stopped model builds no player and moves nothing", .needsAudio)
    func aJumpOnAStoppedModelBuildsNothing() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = try await Self.loaded(file)
        let stood = model.currentTime
        model.stop()
        await model.seek(to: 40)
        #expect(model.player == nil, "a jump rebuilt the queue of a stopped model")
        #expect(model.currentTime == stood, "a jump moved a stopped model: \(model.currentTime)")
        model.play()
        #expect(!model.isPlaying && model.player == nil, "play started a stopped model")
    }
}
#endif
