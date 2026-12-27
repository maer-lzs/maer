// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import Maer

/// A title that ends before anybody heard a second of it has no place of now:
/// the one it stood at keeps its moment, on the device, in the queue and at
/// the server, so it goes over no place another device wrote since.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(1)))
struct HaltUnheardTests {
    /// A title at the place its server names, whose start the server answered.
    private static func device(_ server: CutOffServer, _ id: String, queue: SyncQueue) async throws -> PlayerViewModel {
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.syncQueue = queue
        model.takesTheSession = {}
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        return model
    }

    private static func ownQueue() -> SyncQueue {
        SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
    }

    /// Presses play and waits until the track itself says that it does not load.
    private static func playsAndFails(_ model: PlayerViewModel) async throws {
        // The player says so outside the case's task, where the app's
        // settings would answer: the halt would write its stand there, and
        // the case would find its own untouched.
        let own = OwnSettings.store
        model.takingLoadFailure = { word in OwnSettings.$store.withValue(own) { word() } }
        // The file may have failed in the load already; the hint has to come
        // from this start.
        model.sourceHint = nil
        model.play()
        try #require(model.isPlaying, "the precondition: the title is to play")
        await eventually("the load failed") { model.sourceHint?.kind == .loadFailed }
        try #require(!model.isPlaying, "the precondition: the failure halts")
    }

    /// Leaves the title and waits for every write the halt and the stop began.
    private static func leaves(_ model: PlayerViewModel) async throws {
        model.stop()
        try await TaskWait.required(model.stopRound, "the stop's round")
        await model.waitForTheRunningWrite()
    }

    @Test("the rule: less than the told seconds from the place a play began at is nothing heard; without that place nothing says so")
    func theRule() {
        func nothing(_ place: Double, since began: Double?) -> Bool {
            AccountSwitchHold.nothingWasHeard(at: place, since: began, told: 0.9)
        }
        #expect(nothing(25, since: 25) && nothing(25.5, since: 25) && nothing(24.5, since: 25))
        #expect(!nothing(26, since: 25) && !nothing(15, since: 25))
        #expect(!nothing(25, since: nil) && !nothing(.nan, since: 25))
    }

    @Test("a title that fails before a second was heard leaves the further place another device wrote meanwhile")
    func theOtherPlaceStays() async throws {
        let id = "li_unheard-\(UUID().uuidString)"
        let server = CutOffServer(file: DeadTrack.file, position: 5)
        let model = try await Self.device(server, id, queue: Self.ownQueue())
        try #require(model.currentTime == 5 && ListeningStore.backup(id) == nil, "the precondition: it stands at the server's place")
        let written = server.writes
        (server.position, server.lastUpdate) = (40, RestoreAsksFirstTests.ago(0))
        try await Self.playsAndFails(model)
        let kept = ListeningStore.backup(id)
        try await Self.leaves(model)
        #expect(kept == nil, "the device keeps the old place as one of now: \(String(describing: kept))")
        #expect(server.writes == written && server.position == 40, "the old place went over the other device's: \(server.position)")
    }

    @Test("without a network nothing waits of a title nobody heard, and the next start begins at the other device's place")
    func theNextStartBeginsAtTheOtherPlace() async throws {
        let id = "li_unheard-\(UUID().uuidString)"
        let server = CutOffServer(file: DeadTrack.file, position: 5)
        let queue = Self.ownQueue()
        let model = try await Self.device(server, id, queue: queue)
        try #require(model.currentTime == 5, "the precondition: it stands at the server's place")
        (server.position, server.lastUpdate) = (40, RestoreAsksFirstTests.ago(1))
        server.refuses = true
        try await Self.playsAndFails(model)
        try await Self.leaves(model)
        #expect(queue.pendingUpdate(itemId: id) == nil, "the old place waits: \(String(describing: queue.pendingUpdate(itemId: id)?.currentTime))")
        #expect(ListeningStore.backup(id) == nil, "the device keeps the old place: \(String(describing: ListeningStore.backup(id)))")

        server.refuses = false
        let next = try await Self.device(server, id, queue: queue)
        #expect(next.currentTime == 40, "the next start begins at \(next.currentTime)")
        #expect(server.position == 40, "the next start wrote \(server.position)")
        try await Self.leaves(next)
        ListeningStore.clearBackup(id)
    }

    @Test("an episode that fails before a second was heard keeps its place at the moment it was heard")
    func anEpisodeKeepsItsMoment() async throws {
        let id = "rss:unheard:\(UUID().uuidString)"
        defer { ListeningStore.clearBackup(id) }
        let heardAt = RestoreAsksFirstTests.ago(60)
        ListeningStore.record(id, position: 30, duration: 60, atMs: heardAt)
        let kept = try #require(ListeningStore.mark(id), "the precondition: the place is kept")
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [(DeadTrack.file, 60)])
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.takesTheSession = {}
        await model.load(item: try await source.fetchItemDetail(itemId: id))
        try #require(model.currentTime == 30, "the precondition: it begins at the kept place")
        try await Self.playsAndFails(model)
        try await Self.leaves(model)
        let after = ListeningStore.mark(id)
        #expect(after?.position == 30, "it stands at \(String(describing: after?.position))")
        #expect(after?.updatedAtMs == kept.updatedAtMs, "the old place has the moment of the failure")
    }

    @Test("a place the person chose before any answer, kept nowhere yet, still stays when the title then fails")
    func aChosenPlaceStays() async throws {
        let id = "rss:unheard:\(UUID().uuidString)"
        defer { ListeningStore.clearBackup(id) }
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [(DeadTrack.file, 60)])
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.takesTheSession = {}
        await model.load(item: try await source.fetchItemDetail(itemId: id))
        // An engine that holds no jump: it lands at once.
        model.player = HeldJumpPlayer()
        await model.seek(to: 30)
        try #require(model.currentTime == 30 && ListeningStore.backup(id) == nil, "the precondition: the chosen place is kept nowhere")
        model.play()
        model._testLoadFails(at: 0)
        try #require(!model.isPlaying, "the precondition: the failure halts")
        #expect(ListeningStore.position(id) == 30, "the chosen place is lost: \(String(describing: ListeningStore.position(id)))")
        try await Self.leaves(model)
    }

    @Test("the few seconds a play goes back after a long pause are not heard either: a call before the first sound writes nothing", .heldTrack)
    func theRewindIsNotHeard() async throws {
        let id = "li_unheard-\(UUID().uuidString)"
        let server = CutOffServer(file: try HeldTrack.address(), position: 25)
        let model = try await Self.device(server, id, queue: Self.ownQueue())
        // An engine that holds no jump: each lands at once, and nothing sounds.
        model.player = HeldJumpPlayer()
        let written = server.writes
        model._testPaused(minutesAgo: 5)
        model.play()
        await eventually("the play went back") { model.currentTime == 15 }
        try #require(model.isPlaying && model.currentTime == 15, "the precondition: the play went back and waits")
        model.handleInterruption(began: true, shouldResume: false)
        let kept = ListeningStore.backup(id)
        try await Self.leaves(model)
        #expect(kept == nil, "the device keeps a place nobody heard: \(String(describing: kept))")
        #expect(server.writes == written && server.position == 25, "the server got \(server.position)")
    }

    /// The place the first play went back to is kept nowhere. The second try
    /// begins there, and nobody heard it either.
    @Test("a second play that sounds as little as the first one writes nothing: the place the first went back to is not heard", .heldTrack)
    func theSecondTryIsNotHeard() async throws {
        let id = "li_unheard-\(UUID().uuidString)"
        defer { ListeningStore.clearBackup(id) }
        let server = CutOffServer(file: try HeldTrack.address(), position: 25)
        let model = try await Self.device(server, id, queue: Self.ownQueue())
        try #require(model.currentTime == 25, "the precondition: it stands at the place heard last")
        model.player = HeldJumpPlayer()
        let written = server.writes
        model._testPaused(minutesAgo: 5)
        model.play()
        await eventually("the play went back") { model.currentTime == 15 }
        model.handleInterruption(began: true, shouldResume: false)
        try #require(!model.isPlaying && ListeningStore.backup(id) == nil, "the precondition: the first try left no word")
        model.play()
        try #require(model.isPlaying && model.currentTime == 15, "the precondition: the second try begins where the first went back to")
        model.handleInterruption(began: true, shouldResume: false)
        let kept = ListeningStore.backup(id)
        try await Self.leaves(model)
        #expect(kept == nil, "the device keeps a place nobody heard: \(String(describing: kept))")
        #expect(server.writes == written && server.position == 25, "the server got \(server.position)")
    }

    /// The clock also calls when the player starts and when its time jumps,
    /// before anything sounds.
    @Test("the clock's first call at the place a play begins at keeps nothing, with what was heard it keeps the place", .heldTrack)
    func theClockKeepsNothingUnheard() async throws {
        let id = "li_unheard-\(UUID().uuidString)"
        defer { ListeningStore.clearBackup(id) }
        let server = CutOffServer(file: try HeldTrack.address(), position: 25)
        let model = try await Self.device(server, id, queue: Self.ownQueue())
        let file = OpenEndedItem(at: 25, length: 60)
        model.player = OpenEndedPlayer(file)
        model.play()
        await model.clockCalled(at: .zero).value
        try #require(model.isPlaying && model.currentTime == 25, "the precondition: it plays and nothing sounded")
        #expect(ListeningStore.backup(id) == nil, "the old place has the moment of the press: \(String(describing: ListeningStore.backup(id)))")
        file.stands(at: 27)
        await model.clockCalled(at: .zero).value
        #expect(ListeningStore.backup(id)?.first == 27, "what was heard is not kept: \(String(describing: ListeningStore.backup(id)))")
        try await Self.leaves(model)
    }

    @Test("the timer sends no place a play went back to while its stream still waits, and sends what is heard then", .heldTrack)
    func theTimerSendsNothingUnheard() async throws {
        let id = "li_unheard-\(UUID().uuidString)"
        defer { ListeningStore.clearBackup(id) }
        let server = CutOffServer(file: try HeldTrack.address(), position: 45)
        let model = try await Self.device(server, id, queue: Self.ownQueue())
        let file = OpenEndedItem(at: 45, length: 60)
        model.player = OpenEndedPlayer(file)
        let written = server.writes
        model._testPaused(minutesAgo: 5)
        model.play()
        await eventually("the play went back") { model.currentTime == 35 }
        try #require(model.isPlaying && model.startSourceResolved, "the precondition: it plays, and its start is answered")
        await model.syncProgress(.tick)
        #expect(server.writes == written && server.position == 45, "the server got \(server.position)")
        file.stands(at: 37)
        await model.clockCalled(at: .zero).value
        await model.syncProgress(.tick)
        #expect(server.position == 37, "what was heard does not go out: \(server.position)")
        try await Self.leaves(model)
    }

    /// The timer runs on while nothing plays.
    @Test("after a play nobody heard went back and halted, the timer sends its place over no later one of another device", .heldTrack)
    func theTimerSendsNothingAfterTheHalt() async throws {
        let id = "li_unheard-\(UUID().uuidString)"
        defer { ListeningStore.clearBackup(id) }
        let server = CutOffServer(file: try HeldTrack.address(), position: 25)
        let model = try await Self.device(server, id, queue: Self.ownQueue())
        model.player = HeldJumpPlayer()
        model._testPaused(minutesAgo: 5)
        model.play()
        await eventually("the play went back") { model.currentTime == 15 }
        model.handleInterruption(began: true, shouldResume: false)
        let written = server.writes
        try #require(!model.isPlaying && !model.pauseRecordPending && server.position == 25, "the precondition: the halt owes nothing")
        (server.position, server.lastUpdate) = (40, RestoreAsksFirstTests.ago(0))
        await model.syncProgress(.tick)
        #expect(server.writes == written && server.position == 40, "the server got \(server.position)")
        try await Self.leaves(model)
    }

    /// What ends the playing by way of a pause the person did not press.
    enum EndsByItself: CaseIterable, Sendable { case failedTwice, outputGone, sleepTimer, accountSwitch }

    /// Plays a title whose stream never answers, and ends it. `moves` runs in
    /// between, while it plays.
    private static func playsUntil(_ end: EndsByItself, _ model: PlayerViewModel, moves: () -> Void) async throws {
        // The load says whose place it began at; what follows has to come
        // from this start.
        model.sourceHint = nil
        model.play()
        moves()
        try #require(model.isPlaying && model.sourceHint == nil, "the precondition: the title is to play")
        switch end {
        case .failedTwice:
            let first = try #require(model.player?.currentItem, "the precondition: the title is asked")
            model._testFailPlaying()
            await eventually("the title is asked again") { model.player?.currentItem !== first }
            try #require(model.isPlaying && model.sourceHint == nil, "the precondition: the first failure has its attempt again")
            model._testFailPlaying()
            try #require(model.sourceHint == .trackFailed, "the precondition: the second failure says so")
        case .outputGone:
            model.outputLost()
        case .sleepTimer:
            model.sleepTickPause = { _ in await Task.yield() }
            model.startSleepTimer(minutes: 1.0 / 60, remember: false)
            await eventually("the sleep timer ended") { model.sleepTimerRemaining == nil }
        case .accountSwitch:
            model.holdForAccountSwitch()
        }
        try #require(!model.isPlaying, "the precondition: the playing ended")
    }

    /// The other device wrote its place after the start here was answered.
    @Test("a play nobody heard that ends without the person leaves the further place of another device, also where a pause ends it",
          .heldTrack, arguments: EndsByItself.allCases)
    func aPauseNobodyPressedOwesNothing(_ end: EndsByItself) async throws {
        let id = "li_unheard-\(UUID().uuidString)"
        defer { ListeningStore.clearBackup(id) }
        let server = CutOffServer(file: try HeldTrack.address(), position: 25)
        let model = try await Self.device(server, id, queue: Self.ownQueue())
        try #require(model.currentTime == 25 && ListeningStore.backup(id) == nil, "the precondition: it stands at the server's place")
        let written = server.writes
        (server.position, server.lastUpdate) = (40, RestoreAsksFirstTests.ago(0))
        try await Self.playsUntil(end, model) {}
        let kept = ListeningStore.backup(id)
        try await Self.leaves(model)
        #expect(kept == nil, "the device keeps the old place as one of now: \(String(describing: kept))")
        #expect(server.writes == written && server.position == 40, "the old place went over the other device's: \(server.position)")
    }

    @Test("what was heard before such an end goes out", .heldTrack, arguments: EndsByItself.allCases)
    func aPauseNobodyPressedOwesWhatWasHeard(_ end: EndsByItself) async throws {
        let id = "li_heard-\(UUID().uuidString)"
        defer { ListeningStore.clearBackup(id) }
        let server = CutOffServer(file: try HeldTrack.address(), position: 25)
        let model = try await Self.device(server, id, queue: Self.ownQueue())
        try #require(model.currentTime == 25, "the precondition: it stands at the server's place")
        try await Self.playsUntil(end, model) { model.currentTime = 28 }
        try await Self.leaves(model)
        #expect(server.position == 28, "the server got \(server.position)")
    }
}
#endif
