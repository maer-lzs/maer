// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Testing
@testable import Maer

/// A title whose length nobody names, or whose feed names too short a one
/// and whose file names none. What the player shows grows with the place;
/// that is no length, so the title is never at its end by it.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(3)))
struct OpenLengthTests {
    nonisolated enum Kind: CaseIterable, Sendable { case episode, book }

    private struct Rig {
        let id: String
        let server: RestoreAsksFirstTests.Server
        let queue: SyncQueue
        let model: PlayerViewModel
        let file: OpenEndedItem
        let engine: OpenEndedPlayer

        /// Plays at `place`, and the clock was there.
        func plays(at place: Double) async {
            file.stands(at: place)
            model.isPlaying = true
            await model.clockCalled(at: .zero).value
        }

        func pauses() async {
            model.pause(caller: "witness")
            // may be nil: a pause always leaves its round behind.
            await model.pauseRound?.value
        }
    }

    /// The title of `named` seconds (0 for none) at `place`, playing; the file
    /// names `file` seconds, or nothing.
    private static func rig(_ id: String, named: Double, file: Double? = nil, at place: Double = 600,
                            progressSync: Bool) async throws -> Rig {
        let server = RestoreAsksFirstTests.Server(file: try HeldTrack.address(), id: id, position: 0, minutesAgo: 60)
        server.duration = named
        if !progressSync { server.isMusic(.notKept) }
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.takesTheSession = {}
        let queue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
        model.syncQueue = queue
        model.answerInOwnSettings()
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        // What a play before leaves behind: the start is answered, and it was heard.
        model.startSourceResolved = true
        model.eventSinceLoad = true
        let item = OpenEndedItem(at: place, length: file)
        let engine = OpenEndedPlayer(item)
        model.player = engine
        let rig = Rig(id: id, server: server, queue: queue, model: model, file: item, engine: engine)
        await rig.plays(at: place)
        try #require(model.currentTime == place, "the precondition: it plays at \(place)")
        return rig
    }

    private static func rig(_ kind: Kind, named: Double, file: Double? = nil, at place: Double = 600) async throws -> Rig {
        try await rig(kind == .episode ? "rss:open:\(UUID().uuidString)" : "open-\(UUID().uuidString)",
                      named: named, file: file, at: place, progressSync: kind == .book)
    }

    @Test("a pause in a title without a known length keeps the place, and play goes on there", .heldTrack,
          arguments: Kind.allCases, [0.0, 60])
    func playGoesOnAfterThePause(_ kind: Kind, named: Double) async throws {
        let rig = try await Self.rig(kind, named: named)
        defer { rig.model.stop() }
        await rig.pauses()
        await rig.model.playWithServerCheck(caller: "witness")
        #expect(rig.model.isPlaying)
        #expect(rig.model.currentTime == 600, "it began at \(rig.model.currentTime)")
        #expect(rig.engine.jumps.isEmpty, "it jumped to \(rig.engine.jumps)")
    }

    @Test("an episode without a known length is not heard after a pause, and its stand names no length", .heldTrack,
          arguments: [0.0, 60])
    func aPauseLeavesTheEpisodeUnheard(named: Double) async throws {
        let rig = try await Self.rig(.episode, named: named)
        defer { rig.model.stop() }
        await rig.pauses()
        let stand = try #require(ListeningStore.backup(rig.id), "the pause kept no stand")
        #expect(stand[0] == 600)
        #expect(ProgressMark.markedDuration(stand) == nil, "the stand names a length nobody knows: \(stand)")
        #expect(!ProgressMark.isPlayed(stored: stand, currentDuration: 0, tail: 0), "it counts as heard: \(stand)")
        #expect(!rig.server.finished, "it was sent as finished")
    }

    @Test("a book without a known length goes to its server unfinished", .heldTrack, arguments: [0.0, 60])
    func aPauseSendsTheBookUnfinished(named: Double) async throws {
        let rig = try await Self.rig(.book, named: named)
        defer { rig.model.stop() }
        await rig.pauses()
        #expect(rig.server.position == 600, "the precondition: the pause was sent")
        #expect(!rig.server.finished, "it was sent as finished")
    }

    @Test("without a network the stand waits unfinished and without a length", .heldTrack, arguments: [0.0, 60])
    func theWaitingStandIsUnfinished(named: Double) async throws {
        let rig = try await Self.rig(.book, named: named)
        defer { rig.model.stop() }
        rig.server.offline = true
        await rig.pauses()
        let waiting = try #require(rig.queue.pendingUpdate(itemId: rig.id), "nothing waits")
        #expect(waiting.currentTime == 600)
        #expect(!waiting.isFinished, "it waits as finished")
        #expect(waiting.duration == 0, "it names a length nobody knows: \(waiting.duration)")
    }

    @Test("play after a pause does not jump in a live stream", .heldTrack)
    func aStationGoesOn() async throws {
        let rig = try await Self.rig("radio:rb:\(UUID().uuidString)", named: 0, progressSync: false)
        defer { rig.model.stop() }
        await rig.pauses()
        await rig.model.playWithServerCheck(caller: "witness")
        #expect(rig.model.isPlaying && rig.engine.jumps.isEmpty, "it jumped to \(rig.engine.jumps)")
    }

    @Test("a later place of another device is reached, though this one never heard that far", .heldTrack)
    func anotherDevicesPlaceIsReached() async throws {
        let rig = try await Self.rig(.book, named: 0)
        defer { rig.model.stop() }
        await rig.pauses()
        rig.server.position = 900
        rig.server.finished = false
        rig.server.lastUpdate = Date().timeIntervalSince1970 * 1000 + 60_000
        await rig.model.reconcileWithServer()
        #expect(rig.model.currentTime == 900, "it stands at \(rig.model.currentTime)")
    }

    @Test("a title marked as finished stops, and is taken back at its place", .heldTrack)
    func aMarkNamesTheEnd() async throws {
        let rig = try await Self.rig(.episode, named: 0)
        defer { rig.model.stop() }
        await rig.model.toggleFinished()
        #expect(rig.model.isFinished && !rig.model.isPlaying, "it plays on over the mark")
        let marked = try #require(ListeningStore.backup(rig.id))
        #expect(ProgressMark.isPlayed(stored: marked, currentDuration: 0, tail: 0), "the mark is no mark: \(marked)")
        await rig.model.toggleFinished()
        await rig.plays(at: 600)
        await rig.pauses()
        let stand = try #require(ListeningStore.backup(rig.id))
        #expect(!ProgressMark.isPlayed(stored: stand, currentDuration: 0, tail: 0), "the pause marked it again: \(stand)")
    }

    @Test("the sleep at the end of the track is not offered for a title of one file", .heldTrack)
    func noSleepAtTheEndTheFeedNames() async throws {
        let rig = try await Self.rig(.episode, named: 60)
        defer { rig.model.stop() }
        #expect(!rig.model.canSleepUntilTrackEnd, "it is offered at \(rig.model.currentTime), the feed's end is long past")
    }

    @Test("a stand past the length the feed names opens where it is, one at the end starts over")
    func aStandPastTheFeedsLength() {
        func ended(_ mark: [Double]) -> Bool {
            PlayerCoordinator.isFinishedAtOpen(serverFinished: nil, localMark: mark, duration: 60)
        }
        #expect(!ended([600, 1]))
        #expect(ended([3_650, 1, 3_600]), "a finished stand past the length it names itself is no longer finished")
        #expect(ended([60, 1]) && ended([59.5, 1]) && ended([600, 1, 600]) && ended([ProgressMark.playedSentinel, 1]))
    }

    @Test("a stand that ran past the length before it no longer names it")
    func aPassedLengthIsNotCarried() {
        let passed = ProgressMark.advancing([50, 1_000, 60], position: 600, duration: 0, nowMs: 2_000)
        #expect(ProgressMark.markedDuration(passed) == nil, "\(passed)")
        let within = ProgressMark.advancing([50, 1_000, 60], position: 55, duration: 0, nowMs: 2_000)
        #expect(ProgressMark.markedDuration(within) == 60)
    }

    @Test("a stand past the length the feed names gets no length from it, one within still does")
    func noLengthIsWrittenIntoAPassedStand() {
        #expect(ProgressMark.supplementing([600, 1], duration: 60) == nil)
        let feed = [PodcastProgressHealing.Episode(guid: "a", duration: 60)]
        let healed = PodcastProgressHealing.writes(for: feed) { _ in [600, 1] }
        #expect(healed.isEmpty, "\(healed)")
        #expect(GPodderMergePath.of(local: [600, 1], serverTsMs: 1, serverTotal: 60) == nil)
        #expect(ProgressMark.supplementing([50, 1], duration: 60) == [50, 1, 60])
        #expect(PodcastProgressHealing.writes(for: feed) { _ in [60.5, 1] } == ["a": [60.5, 1, 60]])
    }

    // MARK: The counter cases

    @Test("a title without a known length that was heard to its end is finished and starts over", .heldTrack,
          arguments: Kind.allCases, [0.0, 60])
    func theHeardEndCounts(_ kind: Kind, named: Double) async throws {
        let rig = try await Self.rig(kind, named: named)
        defer { rig.model.stop() }
        await rig.model.finishBook()
        #expect(rig.model.isFinished)
        switch kind {
        case .book:
            #expect(rig.server.finished, "the end was not sent")
        case .episode:
            let stand = try #require(ListeningStore.backup(rig.id), "the end kept no stand")
            #expect(ProgressMark.isPlayed(stored: stand, currentDuration: 0, tail: 0), "\(stand)")
        }
        await rig.model.playWithServerCheck(caller: "witness")
        #expect(rig.model.currentTime < 1, "it began at \(rig.model.currentTime)")
    }

    @Test("a file that names its length is believed over the feed", .heldTrack)
    func theFileNamesTheLength() async throws {
        let rig = try await Self.rig(.episode, named: 60, file: 1_200)
        defer { rig.model.stop() }
        await rig.pauses()
        let stand = try #require(ListeningStore.backup(rig.id))
        #expect(ProgressMark.markedDuration(stand) == 1_200 && !ProgressMark.isPlayed(stored: stand, currentDuration: 60, tail: 0), "\(stand)")
        await rig.plays(at: 1_200)
        await rig.pauses()
        let ended = try #require(ListeningStore.backup(rig.id))
        #expect(ProgressMark.isPlayed(stored: ended, currentDuration: 60, tail: 0), "its real end is none: \(ended)")
        await rig.model.playWithServerCheck(caller: "witness")
        #expect(rig.model.currentTime < 1, "it began at \(rig.model.currentTime)")
    }
}
#endif
