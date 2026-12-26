// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Testing
@testable import Maer

/// A title that was left asks its host nothing any more. The process loads
/// only so many media at a time, and a request without an answer keeps its
/// place there for minutes: enough of them, and not even a file on the
/// device played. The host of each case takes every request, answers none
/// and stays open, so only the player can end them.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(5)))
struct LeftTitlesTests {
    private static func silent() async throws -> LoopbackServer { try await LoopbackServer.start { _ in .silence } }

    /// A folder with one file of sixty seconds.
    private static func fileHere() throws -> (folder: OwnFolder, file: URL) {
        let folder = try OwnFolder()
        return (folder, try folder.write(SilentAudio.wav(seconds: 60), to: "here.wav"))
    }

    @Test("after forty titles left at a host that never answers, a file on the device plays at once", .needsAudio, arguments: LeftBy.allCases)
    func aFilePlaysAfterFortyLeftTitles(left: LeftBy) async throws {
        let (folder, file) = try Self.fileHere()
        defer { folder.remove() }
        let host = try await Self.silent()
        defer { host.stop() }
        let source = HostedTitles(host)
        let here = "here-\(UUID().uuidString)"
        let local: (String) -> [Int: URL] = { $0 == here ? [0: file] : [:] }
        var model = source.model(local: local)
        defer { model.stop() }
        // Measured without the correction: nothing loads any more after 32.
        for _ in 0..<40 {
            let asked = host.requests.count
            await model.load(item: HostedTitles.title())
            model.player?.rate = 1
            // Not required: once the places are taken, no request arrives.
            await holds(within: .seconds(1)) { host.requests.count > asked }
            model = left.leave(model, for: source.model(local: local))
        }
        try #require(!host.requests.isEmpty, "the precondition: the titles asked the host")
        await model.load(item: HostedTitles.title(here))
        model.play(caller: "witness")
        await eventually("the file on the device plays", within: .seconds(5)) { (model.player?.currentTime().seconds ?? 0) > 0 }
    }

    enum Change: CaseIterable { case stop, anotherTitle, queueBuiltAnew }

    @Test("a stop, another title and a queue built anew end what the queue before still asked", arguments: Change.allCases)
    func theQueueBeforeAsksNothing(change: Change) async throws {
        let host = try await Self.silent()
        defer { host.stop() }
        let source = HostedTitles(host)
        let model = source.model()
        defer { model.stop() }
        let title = HostedTitles.title()
        await model.load(item: title)
        await eventually("the title asks its host") { !host.unanswered.isEmpty }
        let (held, asked) = (host.unanswered.count, host.requests.count)
        switch change {
        case .stop: model.stop()
        case .anotherTitle: await model.load(item: HostedTitles.title())
        case .queueBuiltAnew: await model.load(item: title)
        }
        await eventually("only what plays now asks, held=\(held)", within: .seconds(5)) {
            change == .stop ? host.unanswered.isEmpty : host.requests.count > asked && host.unanswered.count <= held
        }
    }

    /// The file that plays, since the player asks for no file behind it while
    /// that one has no answer. The files behind stand in the case below.
    @Test("a file taken out of the queue asks nothing any more")
    func aFileCutFromTheQueue() async throws {
        let host = try await Self.silent()
        defer { host.stop() }
        let model = HostedTitles(host).model()
        defer { model.stop() }
        await model.load(item: HostedTitles.title())
        await eventually("the player asks for the file") { !host.unanswered.isEmpty }
        model._testHoldAhead(at: 0, then: .none)
        #expect(model.player != nil && model._testQueuedTracks().isEmpty, "the precondition: the file is cut, and the player stays")
        await eventually("the file taken out asks nothing", within: .seconds(5)) { host.unanswered.isEmpty }
    }

    enum Taken: CaseIterable { case byAStop, outOfTheQueue }

    /// With a sound setting that does something the app itself reads the
    /// tracks of every queued file, the ones behind the current one too. What
    /// it asked for a file taken out stands while the player goes on, though
    /// the loading was cancelled.
    @Test("with the sound filter on, a title left asks nothing either, and a file taken out of the queue nothing once its title is left",
          arguments: Taken.allCases)
    func theFilterAsksNothingEither(taken: Taken) async throws {
        AppStorageKeys.soundBookValue = SoundBookEdit.defaulting(SoundSetting(presetID: "speech", gain: 1), in: SoundBook())
        let host = try await Self.silent()
        defer { host.stop() }
        let model = HostedTitles(host).model()
        defer { model.stop() }
        let title = HostedTitles.title(files: 2)
        await model.load(item: title)
        try #require(!model.soundSetting.isOff, "the precondition: the filter is on")
        func held(_ index: Int) -> Bool { host.unanswered.contains { $0.path == "/\(title.id)/\(index).wav" } }
        await eventually("the filter asks for both files") { held(0) && held(1) }
        if taken == .outOfTheQueue {
            model._testHoldAhead(at: 1, then: .none)
            #expect(model._testQueuedTracks() == [0], "the precondition: the second file is cut")
            #expect(held(0), "the file that plays lost its request")
        }
        model.stop()
        await eventually("the title left asks nothing", within: .seconds(5)) { host.unanswered.isEmpty }
    }

    enum Next: CaseIterable { case stop, jumpIntoAnotherFile }

    /// The player itself waits only over a stream that plays and whose host
    /// falls silent: the place lies outside what it holds, and it gave the
    /// jump back after eighteen seconds. Over a file that is not ready it
    /// gives it back at once, and on iOS 27 also when the host had cut the
    /// running answer just before; so that answer goes on here. Where the
    /// player gives the jump back all the same, the case is cancelled and
    /// says so: nothing waited, so there is nothing to keep.
    @Test("a jump that waits for a stream gone silent comes back once its queue is let go: its place is kept at a stop, a later jump keeps its own",
          .needsAudio, arguments: Next.allCases)
    func aWaitingJumpComesBack(next: Next) async throws {
        let host = try StreamAccessTests.ExpiringHost(seconds: 3_600, bytesPerSecond: 400_000)
        try await host.start()
        defer { host.stop() }
        let id = "gone-silent-\(UUID().uuidString)"
        let model = PlayerViewModel(provider: StreamAccessTests.ExpiringSource(host), localTracks: { _ in [:] }, isOnline: { true },
                                    stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(metadata: nil, duration: 7_200, chapters: nil, tracks: (0..<2).map {
                ABSAudioTrack(index: $0, startOffset: Double($0) * 3_600, duration: 3_600, contentUrl: "/part-\($0).wav", metadata: nil)
            }),
            userMediaProgress: nil))
        await model._testPlansSettled()
        model.play(caller: "witness")
        await eventually("the stream plays") { (model.player?.currentTime().seconds ?? 0) > 0.5 }
        host.fallSilent(cutting: false)
        let first = Task { await model.seek(to: 2_800) }
        for _ in 0..<100_000 where !model._testJumps { await Task.yield() }
        if await holds(within: .seconds(1), { !model._testJumps }) {
            try Test.cancel("not measured on \(ProcessInfo.processInfo.operatingSystemVersionString): the player gave the jump back at once")
        }
        switch next {
        case .stop: model.stop()
        case .jumpIntoAnotherFile: await model.seek(to: 3_700)
        }
        #expect(await TaskWait.ends(first, within: 5), "the jump waits for a queue that is gone")
        let place = next == .stop ? 2_800.0 : 3_700
        #expect(abs(model.currentTime - place) < 1, "the title stands at \(model.currentTime)")
        if next == .stop {
            #expect(ListeningStore.position(id) == 2_800, "the device holds \(String(describing: ListeningStore.position(id)))")
        }
    }

    /// Starts the jump in an engine that holds it until the case lets it
    /// land: the player gives a jump over a file that is not ready back at once.
    private func waits(_ model: PlayerViewModel, in engine: HeldJumpPlayer, _ jump: @escaping @MainActor () async -> Void) async throws -> Task<Void, Never> {
        engine.holdNextJump()
        model.player = engine
        let task = Task { await jump() }
        for _ in 0..<100_000 where !model._testJumps { await Task.yield() }
        try #require(model._testJumps, "the precondition: the jump waits")
        return task
    }

    @Test("a jump still waiting at the stop is the title's place, unless the title was finished since; coming back after it moves nothing more",
          arguments: [true, false])
    func aJumpAfterTheStop(finished: Bool) async throws {
        let host = try await Self.silent()
        defer { host.stop() }
        let model = HostedTitles(host).model()
        defer { model.stop() }
        await model.load(item: HostedTitles.title())
        let engine = HeldJumpPlayer()
        let jump = try await waits(model, in: engine) { await model.seek(to: 30) }
        if finished { model.finalizeAsFinished() }
        let place = finished ? model.currentTime : 30
        model.stop()
        #expect(model.currentTime == place, "the title was left at \(model.currentTime)")
        let written = model.widgetWrites
        engine.letItLand()
        await jump.value
        #expect(model.currentTime == place, "the stopped title moved to \(model.currentTime)")
        #expect(model.widgetWrites == written, "the stopped title wrote the widget")
    }

    @Test("a finished title that starts over unheard and is left with a jump waiting: a jump in the player is its place, a chapter tapped on its page leaves it finished",
          arguments: [true, false])
    func aJumpInATitleThatStartsOver(inThePlayer: Bool) async throws {
        let host = try await Self.silent()
        defer { host.stop() }
        let model = HostedTitles(host).model()
        defer { model.stop() }
        let title = HostedTitles.title()
        ListeningStore.store(title.id, entry: [60, 1_000, 60], epoch: nil, in: AppStorageKeys.store)
        var told = 0
        model.onStartOverHeard = { told += 1 }
        await model.load(item: title, restart: true)
        #expect(model.startsOverUnheard, "the precondition: nothing of the title was heard yet")
        let engine = HeldJumpPlayer()
        let jump = try await waits(model, in: engine) { if inThePlayer { await model.seek(to: 30) } else { await model.startOver(at: 30) } }
        model.stop()
        engine.letItLand()
        await jump.value
        // may be nil: only a stop that ran has a round
        await model.stopRound?.value
        #expect(ListeningStore.position(title.id) == (inThePlayer ? 30 : 60), "the device holds \(String(describing: ListeningStore.position(title.id)))")
        #expect(told == (inThePlayer ? 1 : 0), "the library was told \(told) times")
    }

    enum Chosen: CaseIterable { case aPlace, aChapter }

    /// The first load finds no address, so the jump loads the title first,
    /// and that asks a host that stays silent.
    @Test("a place chosen in a title that has to be loaded again first is the title's place when it is left before that load ends",
          arguments: Chosen.allCases)
    func aJumpThatWaitsForItsLoad(chosen: Chosen) async throws {
        let host = try await Self.silent()
        defer { host.stop() }
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [("net/one.wav", 60)])
        source.namesAddresses = false
        source.port = host.port
        let id = "loaded-again-\(UUID().uuidString)"
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: try await source.fetchItemDetail(itemId: id))
        try #require(model.needsLoadAgain, "the precondition: the load built nothing")
        source.namesAddresses = true
        let jump = Task {
            switch chosen {
            case .aPlace: await model.seek(to: 30)
            case .aChapter: await model.play(from: 30)
            }
        }
        await eventually("the load asks the host") { !host.unanswered.isEmpty }
        model.stop()
        #expect(await TaskWait.ends(jump, within: 5), "the jump waits for a title that was left")
        #expect(model.currentTime == 30, "the title was left at \(model.currentTime)")
        #expect(ListeningStore.position(id) == 30, "the device holds \(String(describing: ListeningStore.position(id)))")
        #expect(!model.isPlaying && model.player == nil, "the title that was left goes on")
    }

    @Test("the app ends or leaves the front while a jump waits: its place is kept on the device, unless the title was finished since, and the jump lands all the same",
          arguments: [false, true])
    func theAppEndsInAWaitingJump(finished: Bool) async throws {
        let host = try await Self.silent()
        defer { host.stop() }
        let source = HostedTitles(host), model = source.model()
        defer { model.stop() }
        let title = HostedTitles.title()
        await model.load(item: title)
        let coordinator = CoordinatorRig.make(provider: source)
        coordinator._testAdopt(model)
        let engine = HeldJumpPlayer()
        let jump = try await waits(model, in: engine) { await model.seek(to: 30) }
        if finished { model.finalizeAsFinished() }
        MaerApp.settleRows(under: BulkImportTests.FakeWork(), player: coordinator)
        #expect((ListeningStore.position(title.id) == 30) == !finished,
                "the device holds \(String(describing: ListeningStore.position(title.id)))")
        engine.letItLand()
        await jump.value
        if !finished {
            #expect(model.currentTime == 30 && ListeningStore.position(title.id) == 30, "the jump was lost: \(model.currentTime)")
        }
    }

    enum MarkedIn: CaseIterable { case bookInThePlayer, episodeInThePlayer, onItsPage }

    /// In the player the mark waits for a write that runs, on the page of a
    /// book for its own.
    @Test("a title marked as finished and left before the mark landed keeps no waiting jump, and the mark stays", arguments: MarkedIn.allCases)
    func aMarkOnItsWayEndsTheWaitingJump(marked: MarkedIn) async throws {
        let host = try await Self.silent()
        defer { host.stop() }
        let id = "marked-\(UUID().uuidString)"
        let server = CutOffServer(file: "unused", position: 5)
        server.stream = host.url("/\(id)/0.wav")
        let queue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.syncQueue = queue
        defer { model.stop() }
        let detail = try await server.fetchItemDetail(itemId: id)
        await model.load(item: detail)
        model.startSourceResolved = true
        let coordinator = CoordinatorRig.make(provider: server)
        coordinator._testAdopt(model)
        let item = LibraryItem(id: id, media: detail.media, addedAt: nil)
        let engine = HeldJumpPlayer()
        let jump = try await waits(model, in: engine) { await model.seek(to: 30) }

        server.holdsNextWrite = true
        var running: Task<Void, Never>?
        if marked != .onItsPage {
            running = Task { await model.syncProgress(.seek) }
            await server.untilHolding()
        }
        let mark = Task { @MainActor in
            switch marked {
            case .bookInThePlayer: _ = await model.markWithTheBookDoor(item, coordinator: coordinator, libraryViewModel: nil)
            case .episodeInThePlayer: await model.toggleFinished()
            case .onItsPage:
                _ = await BookFinishMark.apply(LibraryEntry(item: item, progress: nil), target: true, progress: nil, provider: server,
                                               coordinator: coordinator, libraryViewModel: nil, sync: queue, upNext: coordinator.orders)
            }
        }
        await eventually("the mark ends the waiting jump") { model.jumpToKeep == nil }
        await server.untilHolding()
        model.stop()
        #expect(ListeningStore.backup(id)?.first != 30, "the device keeps the place of the jump behind the mark")
        server.release()
        // may be nil: the page's mark waits for no write that runs
        await running?.value
        await mark.value
        engine.letItLand()
        await jump.value
        // may be nil: only a stop that ran has a round
        await model.stopRound?.value
        #expect(server.position == 60, "the mark did not land: \(server.position)")
        #expect(ListeningStore.backup(id)?.first != 30 && queue.pendingUpdate(itemId: id) == nil, "a place waits behind the mark")
    }

    @Test("a title that goes on loses nothing: over its files and back, and built anew", .needsAudio)
    func theTitleThatGoesOn() async throws {
        let (folder, file) = try Self.fileHere()
        defer { folder.remove() }
        let host = try await Self.silent()
        defer { host.stop() }
        let model = HostedTitles(host).model(local: { _ in [0: file, 1: file] })
        defer { model.stop() }
        let title = HostedTitles.title(files: 2)
        func stands(at time: Double, _ queue: [Int]) async {
            await eventually("the player stands at \(time) of its file") {
                model.player?.currentItem?.status == .readyToPlay && abs((model.player?.currentTime().seconds ?? -1) - time) < 0.5
            }
            #expect(model._testQueuedTracks() == queue)
        }
        await model.load(item: title)
        await model.seek(to: 70)
        await stands(at: 10, [1])
        await model.seek(to: 5)
        await stands(at: 5, [0, 1])
        await model.load(item: title)
        // Where it begins is the matter of its stored stand, not of this case.
        await stands(at: model.currentTime, [0, 1])
        let from = model.player?.currentTime().seconds ?? 0
        model.play(caller: "witness")
        await eventually("the title built anew plays") { (model.player?.currentTime().seconds ?? 0) > from }
        #expect(host.requests.isEmpty, "a file on the device was asked of the host")
    }
}
#endif
