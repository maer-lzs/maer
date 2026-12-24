// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A title heard to its end begins at its beginning when it is played
/// again, on every way that plays it. The start over is a stand of its own
/// moment: the old one at the end does not take the player back, and one
/// another device writes later does.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(3)))
struct ReplayFromStartTests {
    /// The ways that open a title without setting its mark back first.
    nonisolated enum Way: String, CaseIterable, Sendable {
        /// A row of the car, a tile, a list of Siri: the open by gesture.
        case opened
        /// The row of a widget, Siri and the shortcut that name a title.
        case named
        /// The play of a widget without an open player.
        case lastPlayed
        /// Up Next, after the title before it ended.
        case upNext
        /// The first title of a list or a folder, which always starts over.
        case collection
    }

    private static func title(_ id: String) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil), addedAt: nil)
    }

    private static func ago(_ minutes: Double) -> Double { Date().timeIntervalSince1970 * 1000 - minutes * 60_000 }

    private static func play(_ id: String, by way: Way, on coordinator: PlayerCoordinator) async throws {
        switch way {
        case .opened:
            await coordinator.open(item: title(id))
        case .named:
            await coordinator.resume(namedItemId: id, by: .view, resolve: { asked, _, _ in Self.title(asked) })
        case .lastPlayed:
            await coordinator.resume(namedItemId: nil, by: .view, lastPlayedId: id, resolve: { asked, _, _ in Self.title(asked) })
        case .upNext:
            let before = "before-\(UUID().uuidString)"
            await coordinator.open(item: title(before), autoplay: false)
            coordinator.orders.playLast(id)
            let running = try #require(coordinator.viewModel, "the precondition: a title is open")
            running.onBookFinished?(before)
            await eventually("Up Next opened the title") { coordinator.activeItem?.id == id && !coordinator.isAdvancing }
            ListeningStore.clearBackup(before)
        case .collection:
            await coordinator.playInOrder(items: [title(id)])
        }
    }

    /// Runs a case with a feed episode and its stand. The feed says a minute,
    /// whatever `length` the episode has.
    private static func with(stand: Double, length: Double = 60, _ body: (String, PlayerCoordinator) async throws -> Void) async throws {
        let file = try TickWorkTests().tone(seconds: length)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "rss:replay:\(UUID().uuidString)"
        ListeningStore.record(id, position: stand, duration: length, atMs: ago(60))
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [(file.path, 60)])
        let coordinator = CoordinatorRig.make(provider: source)
        coordinator.route = { _ in source }
        coordinator.known = { Self.title($0) }
        defer {
            coordinator.viewModel?.stop()
            ListeningStore.clearBackup(id)
        }
        try await Reachability.$assumed.withValue(true) { try await body(id, coordinator) }
    }

    @Test("an episode heard to its end begins at its beginning, whatever plays it", .needsAudio, arguments: Way.allCases)
    func aFinishedEpisodeStartsOver(_ way: Way) async throws {
        try await Self.with(stand: 60) { id, coordinator in
            try await Self.play(id, by: way, on: coordinator)
            let model = try #require(coordinator.viewModel, "nothing opened")
            #expect(coordinator.activeItem?.id == id, "another title plays: \(coordinator.activeItem?.id ?? "none")")
            #expect(model.currentTime < 20, "it began at \(model.currentTime)")
            #expect(model.isPlaying && !model.isFinished)
        }
    }

    @Test("the first title of a list starts over from the middle too", .needsAudio)
    func aListStartsItsFirstTitleOver() async throws {
        try await Self.with(stand: 30) { id, coordinator in
            try await Self.play(id, by: .collection, on: coordinator)
            #expect((coordinator.viewModel?.currentTime ?? 60) < 20, "it began at \(coordinator.viewModel?.currentTime ?? -1)")
        }
    }

    @Test("a begun episode goes on where it stands", .needsAudio, arguments: [Way.opened, .named, .lastPlayed, .upNext])
    func aBegunEpisodeGoesOn(_ way: Way) async throws {
        try await Self.with(stand: 30) { id, coordinator in
            try await Self.play(id, by: way, on: coordinator)
            #expect((coordinator.viewModel?.currentTime ?? 0) >= 29, "it began at \(coordinator.viewModel?.currentTime ?? -1)")
        }
    }

    @Test("an episode longer than its feed says goes on where it stands, past the feed's end", .needsAudio,
          arguments: [Way.opened, .named, .lastPlayed, .upNext])
    func aLongerEpisodeThanItsFeedSaysGoesOn(_ way: Way) async throws {
        try await Self.with(stand: 80, length: 120) { id, coordinator in
            try await Self.play(id, by: way, on: coordinator)
            #expect((coordinator.viewModel?.currentTime ?? 0) >= 79, "it began at \(coordinator.viewModel?.currentTime ?? -1)")
            #expect((ListeningStore.position(id) ?? 0) >= 79, "the stand went: \(String(describing: ListeningStore.position(id)))")
        }
    }

    @Test("an episode finished elsewhere, whose file is longer than its feed says, begins at its beginning", .needsAudio)
    func anImportedEndPastTheFeedsLengthStartsOver() async throws {
        try await Self.with(stand: 30, length: 80) { id, coordinator in
            let foreign = ForeignListeningState(feedURL: nil, position: 80, finished: true, stampedAt: Self.ago(1))
            let taken = try #require(ForeignStateMerge.adoption(local: nil, foreign: foreign, duration: 60))
            try #require(taken.entry[0] == 80 && ProgressMark.markedDuration(taken.entry) == 60,
                         "the precondition: the stand lies past the length it names")
            ListeningStore.store(id, entry: taken.entry, epoch: nil)
            try await Self.play(id, by: .opened, on: coordinator)
            #expect(coordinator.activeItem?.id == id, "another title plays")
            #expect((coordinator.viewModel?.currentTime ?? 80) < 20, "it began at \(coordinator.viewModel?.currentTime ?? -1)")
        }
    }

    // MARK: A title that lies open at its end

    /// How a title that was restored without playing is played.
    nonisolated enum Play: CaseIterable, Sendable { case button, widget, tile }

    @Test("a finished title restored without playing begins at its beginning when it is played", .needsAudio, arguments: Play.allCases)
    func aRestoredFinishedTitleStartsOver(_ play: Play) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "replay-restored-\(UUID().uuidString)"
        // Finished elsewhere: this device holds no stand of it, so the
        // restore did not clear it from the bar.
        let server = RestoreAsksFirstTests.Server(file: file.path, id: id, position: 60, minutesAgo: 60)
        server.finished = true
        let coordinator = CoordinatorRig.make(provider: server)
        coordinator.route = { _ in server }
        defer {
            coordinator.viewModel?.stop()
            ListeningStore.clearBackup(id)
            ListeningStore.forgetUserDeleted(id)
        }
        try await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: Self.title(id), autoplay: false, origin: .restore)
            let model = try #require(coordinator.viewModel, "the precondition: the title was restored")
            try #require(model.currentTime >= 59 && !model.isPlaying, "the precondition: it lies open at its end")
            #expect(server.writes.isEmpty, "the restore wrote: \(server.writes)")
            switch play {
            case .button: await model.playWithServerCheck(caller: "remote play")
            case .widget: await coordinator.resume(namedItemId: nil, by: .view)
            case .tile: await coordinator.open(item: Self.title(id))
            }
            await eventually("the title plays from its beginning") { model.isPlaying && model.currentTime < 20 }
            #expect(coordinator.viewModel === model && model.isPlaying)
            #expect(model.currentTime < 20, "it began at \(model.currentTime)")
            await eventually("the server learned the new beginning") { !server.finished && server.position < 20 }
            #expect(!server.finished && server.position < 20, "the server holds \(server.position)")
        }
    }

    /// Nobody asked for the beginning: the player took the stand at the end
    /// for the last word, and the answer that came later knows better.
    @Test("a title at its end that starts over without an answer gives way to another device's later place, and goes out without one",
          .needsAudio, .ownStores, arguments: [true, false], [true, false])
    func aStartOverWithoutAnAnswer(anotherWentOn: Bool, jumps: Bool) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "replay-late-\(UUID().uuidString)"
        let server = RestoreAsksFirstTests.Server(file: file.path, id: id, position: 60, minutesAgo: 60)
        server.finished = true
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.syncQueue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        try #require(model.currentTime >= 59, "the precondition: it lies open at its end")
        server.offline = true
        await model.playWithServerCheck(caller: "witness")
        try #require(model.isPlaying && model.currentTime < 20 && !model.startSourceResolved,
                     "the precondition: it started over and nobody answered")
        if jumps { await model.seek(to: 10) }
        if anotherWentOn {
            server.position = 30
            server.finished = false
            server.lastUpdate = Self.ago(1)
        }
        server.offline = false
        await model.reconcileWithServer()
        if anotherWentOn {
            #expect(model.currentTime >= 29, "the other device's place is not taken: \(model.currentTime)")
            #expect(server.writes.allSatisfy { $0 >= 29 }, "the start over went over it: \(server.writes)")
        } else {
            #expect(model.currentTime < 20, "the old end came back: \(model.currentTime)")
            await eventually("the start over goes out once it is heard") { !server.finished }
            #expect(!server.finished && server.position < 20, "the server holds \(server.position)")
        }
    }

    @Test("a long title that starts over without an answer asks no question, and what is heard waits", .needsAudio, .ownStores)
    func aLongStartOverAsksNothing() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("replay-long-\(UUID().uuidString).wav")
        try SilentAudio.wav(seconds: 600).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "replay-long-\(UUID().uuidString)"
        let server = RestoreAsksFirstTests.Server(file: file.path, id: id, position: 600, minutesAgo: 60)
        server.duration = 600
        server.finished = true
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.syncQueue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        server.offline = true
        await model.playWithServerCheck(caller: "witness")
        try #require(model.isPlaying && model.currentTime < 20, "the precondition: it started over")
        await eventually("a second of it was heard") { !model.startsOverUnheard && model.currentTime > 0.9 }
        await model.syncProgress(.tick)
        #expect(model.pendingServerConflict == nil, "the player asks about its own start over")
        #expect((model.syncQueue.pendingUpdate(itemId: id)?.currentTime ?? 600) < 20, "what is heard waits nowhere")
    }

    // MARK: Whose stand moves a start over

    /// A player that started an episode over whose old stand is its end.
    private static func startedOver(_ id: String, track: URL?) async throws -> PlayerViewModel {
        ListeningStore.record(id, position: 60, duration: 60, atMs: ago(60))
        // A source without a sign-in: a stream is not asked before it is queued.
        let source = FailedLoadTests.MovingSource()
        source.second = try #require(track, "the precondition: the track has an address")
        let item = LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: [
                ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: "second", metadata: nil),
            ]),
            userMediaProgress: nil)
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: item, restart: true)
        do {
            try #require(model.currentTime == 0, "the precondition: the start over stands at the beginning")
        } catch {
            model.stop()
            throw error
        }
        return model
    }

    @Test("the old stand does not move a start over, one another device writes after it does", .heldTrack, .ownStores)
    func onlyALaterStandMovesIt() async throws {
        let id = "rss:replay-stand:\(UUID().uuidString)"
        let model = try await Self.startedOver(id, track: URL(string: try HeldTrack.address()))
        defer { model.stop() }
        #expect(model.storedStandTarget() == nil, "the old end takes the player back")
        ListeningStore.record(id, position: 25, duration: 60, atMs: Date().timeIntervalSince1970 * 1000 + 60_000)
        #expect(model.storedStandTarget() == 25, "the other device's later place does not win")
    }

    @Test("the claim another device left before a start over does not move it, a later one does", .needsAudio, .ownStores,
          arguments: [(after: -30.0, moves: false), (after: 1.0, moves: true)])
    func onlyALaterClaimMovesIt(after minutes: Double, moves: Bool) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "rss:replay-claim:\(UUID().uuidString)"
        let model = try await Self.startedOver(id, track: file)
        defer { model.stop() }
        let claim = PlaybackClaim(deviceId: "another-device", itemId: id, t: Self.ago(-minutes), position: 45)
        // It arrived just now, whatever moment it carries.
        model.foreignClaim = { (claim, Date().timeIntervalSince1970 * 1000) }
        await model.playWithServerCheck(caller: "witness")
        #expect((model.currentTime >= 44) == moves, "it plays at \(model.currentTime)")
    }

    @Test("a start over that was left before anything was heard leaves the episode heard", .heldTrack, .ownStores)
    func aStartOverNobodyHeardChangesNothing() async throws {
        let id = "rss:replay-left:\(UUID().uuidString)"
        let model = try await Self.startedOver(id, track: URL(string: try HeldTrack.address()))
        model.stop()
        try await TaskWait.required(model.stopRound, "the stop's round")
        #expect(ListeningStore.backup(id)?.first == 60, "the old stand went: \(String(describing: ListeningStore.backup(id)))")
    }
}
#endif
