// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Combine
import Foundation
import Testing
@testable import Maer

/// A place tapped in a paused title: a chapter, a song of the album, a part
/// of a series. It plays from there, and the place left is not heard before
/// it, nor instead of it.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(3)))
struct PlayFromAChosenPlaceTests {
    /// The two ways a tapped place reaches a title that stands in the player.
    nonisolated enum Way: CaseIterable, Sendable {
        /// The chapters on the page of the book in the player.
        case page
        /// An open with a jump: a song of an album, also in the car, a
        /// chapter of an episode, a part of a series.
        case open
    }

    nonisolated enum Elsewhere: CaseIterable, Sendable { case laterStand, claim }

    /// A title of sixty seconds that stands paused at ten.
    @MainActor
    private final class Rig {
        let way: Way
        let id = "rss:chosen-\(UUID().uuidString):ep"
        let host: TitleHost
        let engine = HeldJumpPlayer()
        let coordinator: PlayerCoordinator
        let model: PlayerViewModel
        private var hearing: [AnyCancellable] = []
        /// Where the title stood at every start.
        private(set) var starts: [Double] = []
        /// How often the server had been asked about the title at every start.
        private(set) var askedAtStart: [Int] = []
        /// What the player showed as a wait, in order.
        private(set) var waits: [Bool] = []

        /// `real` keeps the player the load built.
        init(_ way: Way, real: Bool = false) async throws {
            self.way = way
            let host = try TitleHost(), coordinator = host.coordinator()
            // With the stamps unknown the mirror of the standby title leaves
            // this one, to which no pointer leads.
            coordinator.choiceStamps = { nil }
            self.host = host
            self.coordinator = coordinator
            switch way {
            case .page:
                model = try await host.player(id)
            case .open:
                let title = TitleHost.item(id)
                await Reachability.$assumed.withValue(true) { await coordinator.open(item: title, autoplay: false, origin: .mirror) }
                model = try #require(coordinator.viewModel, "the precondition: the title stands in the player")
            }
            try #require(model.player?.currentItem != nil, "the precondition: the title is loaded")
            model.answerInOwnSettings()
            model.takesTheSession = {}
            model.foreignClaim = { (nil, nil) }
            if !real { model.player = engine }
            model.currentTime = 10
            hearing = [model.playbackStarts.sink { [weak self] in self?.notesTheStart() },
                       model.$waitsOnTheStream.dropFirst().removeDuplicates().sink { [weak self] in self?.waits.append($0) }]
        }

        private func notesTheStart() {
            starts.append(model.currentTime)
            askedAtStart.append(host.asked.count)
        }

        /// The person taps the place.
        func taps(_ place: Double) -> Task<Void, Never> {
            Task {
                switch way {
                case .page:
                    await model.play(from: place, caller: "witness")
                case .open:
                    await Reachability.$assumed.withValue(true) {
                        await coordinator.open(item: TitleHost.item(id), thenSeekTo: place)
                    }
                }
            }
        }

        /// The same, and the engine holds the jump.
        func tapsAndWaits(_ place: Double) async throws -> Task<Void, Never> {
            engine.holdNextJump()
            let tap = taps(place)
            await eventually("the jump is on its way") { model.personsJump != nil }
            try #require(model.personsJump != nil && model._testJumps, "the precondition: the jump waits")
            return tap
        }

        func end() {
            model.stop()
            engine.letItLand()
            host.release(id)
            host.remove()
        }
    }

    private static func with(_ way: Way, real: Bool = false, _ body: (Rig) async throws -> Void) async throws {
        let rig = try await Rig(way, real: real)
        defer { rig.end() }
        try await body(rig)
    }

    /// Whatever the tap left behind has run.
    private static func settles() async {
        for _ in 0..<1_000 { await Task.yield() }
    }

    // MARK: The place left

    @Test("a place tapped in a paused title: the start waits for the jump, shows the wait and begins there", arguments: Way.allCases)
    func theStartWaitsForTheJump(_ way: Way) async throws {
        try await Self.with(way) { rig in
            let tap = try await rig.tapsAndWaits(30)
            #expect(!(await holds(within: .milliseconds(500)) { !rig.starts.isEmpty }), "it sounds at \(rig.starts) before the jump landed")
            #expect(!rig.model.isPlaying && rig.model.currentTime == 10)
            #expect(rig.waits == [true], "the player shows no wait: \(rig.waits)")
            rig.engine.letItLand()
            await tap.value
            await eventually("it plays") { rig.model.isPlaying }
            #expect(rig.starts == [30], "it began at \(rig.starts)")
            #expect(rig.model.currentTime == 30 && rig.waits.last == false)
        }
    }

    /// A resume after some minutes steps back a little, around the place left.
    /// The place left is 40: before it, nearer to it than the step is long on
    /// either side, and behind it.
    @Test("a place tapped after a long pause stands: no step back takes the title to the place left",
          arguments: Way.allCases, [5.0, 35, 45, 55])
    func aLongPause(_ way: Way, at place: Double) async throws {
        try await Self.with(way) { rig in
            rig.model.currentTime = 40
            rig.model._testPaused(minutesAgo: 90)
            await rig.taps(place).value
            await eventually("it plays") { rig.model.isPlaying }
            await Self.settles()
            #expect(rig.model.currentTime == place, "the tap is lost, the title stands at \(rig.model.currentTime)")
            #expect(rig.starts == [place], "it began at \(rig.starts)")
        }
    }

    @Test("a place tapped is newer than what another device left: the title does not go there first", arguments: Way.allCases, Elsewhere.allCases)
    func anotherDevicesPlace(_ way: Way, _ elsewhere: Elsewhere) async throws {
        try await Self.with(way) { rig in
            let nowMs = Date().timeIntervalSince1970 * 1000
            switch elsewhere {
            case .laterStand:
                ListeningStore.record(rig.id, position: 45, duration: 60, atMs: nowMs)
            case .claim:
                let claim = PlaybackClaim(deviceId: "another-device", itemId: rig.id, t: nowMs, position: 45)
                rig.model.foreignClaim = { (claim, Date().timeIntervalSince1970 * 1000) }
            }
            await rig.taps(30).value
            await eventually("it plays") { rig.model.isPlaying }
            await Self.settles()
            #expect(rig.starts == [30] && rig.model.currentTime == 30, "it began at \(rig.starts), stands at \(rig.model.currentTime)")
        }
    }

    /// Nothing is waited for on the way into another file of the device: the
    /// jump has landed before the start is asked.
    @Test("a place tapped in another file on the device begins there, whatever another device left", .needsAudio)
    func anotherFileOnTheDevice() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let (model, id) = try await Self.twoFiles(host.file.path, host.file.path)
        defer { model.stop() }
        ListeningStore.record(id, position: 45, duration: 120, atMs: Date().timeIntervalSince1970 * 1000)
        var starts: [Double] = []
        let hearing = model.playbackStarts.sink { starts.append(model.currentTime) }
        defer { hearing.cancel() }
        await model.play(from: 90, caller: "witness")
        await eventually("it plays in the second file") { model.isPlaying && model._testQueuedTracks() == [1] }
        await Self.settles()
        #expect(starts == [90] && model.currentTime >= 90, "it began at \(starts), stands at \(model.currentTime)")
    }

    // MARK: A jump that is refused

    @Test("a place tapped that cannot be loaded: the sentence is said, and the place left does not sound")
    func aRefusedPlace() async throws {
        let host = try StreamAccessTests.ExpiringHost(seconds: 600, bytesPerSecond: 400_000)
        try await host.start()
        let model = try await PlayWaitsForTheJumpTests.inParts(host, "rss:refused-\(UUID().uuidString):ep")
        defer { model.stop() }
        try #require(model._testQueuedTracks().first == 0, "the precondition: the first part is loaded")
        model.currentTime = 100
        var starts: [Double] = []
        let hearing = model.playbackStarts.sink { starts.append(model.currentTime) }
        defer { hearing.cancel() }
        var said: [PlaybackNotice.Kind] = []
        let saying = model.$sourceHint.compactMap { $0?.kind }.sink { said.append($0) }
        defer { saying.cancel() }
        // Nobody answers for any part now: the loaded one fails as well, and
        // its own sentence may follow the one of the jump.
        host.stop()
        await model.play(from: 2_500, caller: "witness")
        await eventually("the jump has ended", within: .seconds(20)) { model.personsJump == nil && model.sourceHint != nil }
        await Self.settles()
        #expect(starts.isEmpty && !model.isPlaying && model.currentTime == 100, "it sounds at \(starts), stands at \(model.currentTime)")
        #expect(said.contains(.cannotPlay), "nothing says why it does not play, only \(said)")
    }

    @Test("a place tapped that is refused in the same step does not sound the place left either")
    func aPlaceRefusedAtOnce() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let (model, _) = try await Self.twoFiles(host.file.path, "nowhere")
        defer { model.stop() }
        var starts: [Double] = []
        let hearing = model.playbackStarts.sink { starts.append(model.currentTime) }
        defer { hearing.cancel() }
        await model.play(from: 90, caller: "witness")
        await eventually("the sentence is said") { model.sourceHint?.kind == .cannotPlay }
        await Self.settles()
        #expect(starts.isEmpty && !model.isPlaying && model.currentTime == 10, "it sounds at \(starts), stands at \(model.currentTime)")
    }

    /// A title of two files of sixty seconds that stands at ten.
    private static func twoFiles(_ first: String, _ second: String) async throws -> (PlayerViewModel, String) {
        let id = "rss:files-\(UUID().uuidString):ep"
        let model = PlayerViewModel(provider: FailedLoadTests.MovingSource(), localTracks: { _ in [:] }, isOnline: { true },
                                    stats: OwnStats.make())
        model.answerInOwnSettings()
        model.takesTheSession = {}
        model.foreignClaim = { (nil, nil) }
        await model.load(item: LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(metadata: nil, duration: 120, chapters: nil,
                                    tracks: [first, second].enumerated().map {
                                        ABSAudioTrack(index: $0.offset, startOffset: Double($0.offset) * 60, duration: 60,
                                                      contentUrl: $0.element, metadata: nil)
                                    }),
            userMediaProgress: nil))
        try #require(model._testQueuedTracks().first == 0, "the precondition: the first file is loaded")
        model.currentTime = 10
        return (model, id)
    }

    // MARK: What must keep getting through

    @Test("a place tapped while the title plays: it plays on from there", arguments: Way.allCases)
    func whileItPlays(_ way: Way) async throws {
        try await Self.with(way) { rig in
            rig.model.play(caller: "witness")
            try #require(rig.model.isPlaying, "the precondition: the title plays")
            await rig.taps(30).value
            await eventually("the title goes there") { rig.model.currentTime == 30 }
            await Self.settles()
            #expect(rig.model.isPlaying && rig.model.currentTime == 30, "it stands at \(rig.model.currentTime)")
        }
    }

    nonisolated enum Server: CaseIterable, Sendable { case refuses, neverAnswers }

    /// The time it takes stands in the log, for whoever reads it.
    @Test("a place tapped on the device plays there at once, though the server says nothing about the title", arguments: Way.allCases, Server.allCases)
    func withoutAnAnswer(_ way: Way, _ server: Server) async throws {
        try await Self.with(way) { rig in
            switch server {
            case .refuses: rig.host.refuses.insert(rig.id)
            case .neverAnswers: rig.host.holds.insert(rig.id)
            }
            let asked = rig.host.asked.count
            let clock = ContinuousClock(), began = clock.now
            let tap = rig.taps(30)
            await eventually("it plays", within: .seconds(5)) { rig.model.isPlaying }
            let after = clock.now - began
            print("CHOSENPLACEWITHOUTANSWER way=\(way) server=\(server) starts_after=\(after)")
            #expect(rig.askedAtStart == [asked], "the server was asked before the start, \(rig.askedAtStart) times after \(asked)")
            await tap.value
            #expect(rig.starts == [30] && rig.model.currentTime == 30, "it began at \(rig.starts), stands at \(rig.model.currentTime)")
        }
    }

    @Test("a place tapped after the end plays there, and the title does not start over", .needsAudio, arguments: Way.allCases)
    func afterTheEnd(_ way: Way) async throws {
        try await Self.with(way, real: true) { rig in
            rig.model.player?.removeAllItems()
            rig.model.currentTime = 60
            await rig.taps(30).value
            await eventually("the queue is built anew") { rig.model._testQueuedTracks() == [0] && rig.model.isPlaying }
            await Self.settles()
            #expect(rig.starts == [30], "it began at \(rig.starts)")
            #expect((30.0..<45).contains(rig.model.currentTime) && !rig.model.startsOverUnheard, "it stands at \(rig.model.currentTime)")
        }
    }

    @Test("a pause right after the tap wins: the title stands at the place and is silent", arguments: Way.allCases)
    func aPauseRightAfter(_ way: Way) async throws {
        try await Self.with(way) { rig in
            let tap = try await rig.tapsAndWaits(30)
            rig.model.pause()
            rig.engine.letItLand()
            await tap.value
            await Self.settles()
            #expect(rig.starts.isEmpty && !rig.model.isPlaying, "it began at \(rig.starts)")
            #expect(rig.model.currentTime == 30, "it stands at \(rig.model.currentTime)")
        }
    }

    nonisolated struct Second: Sendable, CustomTestStringConvertible {
        let place: Double, afterAPause: Bool
        var testDescription: String { "\(place)\(afterAPause ? " after a pause" : "")" }
        static let all = [Second(place: 45, afterAPause: false), Second(place: 45, afterAPause: true),
                          Second(place: 30, afterAPause: false), Second(place: 30, afterAPause: true)]
    }

    /// The engine lets the second jump land and holds the first to the end.
    @Test("tapped again while the first jump is on its way, the same place or another: it begins at the later tap, also after a pause between them",
          arguments: Way.allCases, Second.all)
    func aSecondTapMeanwhile(_ way: Way, _ second: Second) async throws {
        try await Self.with(way) { rig in
            _ = try await rig.tapsAndWaits(30)
            if second.afterAPause { rig.model.pause() }
            _ = rig.taps(second.place)
            await eventually("it plays") { rig.model.isPlaying && rig.model.currentTime == second.place }
            await Self.settles()
            #expect(rig.model.isPlaying && rig.model.currentTime == second.place, "it stands at \(rig.model.currentTime)")
            #expect(!rig.starts.isEmpty && rig.starts.allSatisfy { $0 == second.place }, "it began at \(rig.starts)")
        }
    }

    @Test("the same place tapped twice in a row plays there once", arguments: Way.allCases)
    func theSameTapTwice(_ way: Way) async throws {
        try await Self.with(way) { rig in
            let first = rig.taps(30), second = rig.taps(30)
            await first.value
            await second.value
            await eventually("it plays") { rig.model.isPlaying }
            await Self.settles()
            #expect(rig.model.isPlaying && rig.model.currentTime == 30, "it stands at \(rig.model.currentTime)")
            #expect(rig.starts == [30], "it began at \(rig.starts)")
        }
    }

    // MARK: The server asked beside

    nonisolated enum Network: CaseIterable, Sendable {
        /// The server takes the jump late.
        case slowWrite
        /// The title is loaded, and the server is out of reach since.
        case lost
        /// The title was loaded without the server, too.
        case neverThere
    }

    /// The server holds what another device wrote before the tap, behind it
    /// or ahead, and this device learns of it only while it plays.
    @Test("a place tapped stays when the server answers while it plays, and names an older place of another device",
          arguments: Network.allCases, [10.0, 80])
    func theServerAnswersWhileItPlays(_ network: Network, elsewhere: Double) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let (server, model) = try Self.atAServer(folder)
        defer {
            server.letTheWriteLand()
            model.stop()
        }
        // The network is back with the first try after the start.
        model.reconcilePause = { _ in
            server.refusesReads = false
            server.refusesWrites = false
        }
        let known = server.detail(position: 50, lastUpdate: RestoreAsksFirstTests.ago(60))
        if network == .neverThere {
            server.refusesReads = true
            server.refusesWrites = true
        }
        await model.load(item: known, isOfflineFallback: network == .neverThere)
        try #require(model.startSourceResolved == (network != .neverThere), "the precondition: whether the start is answered")
        model.player = HeldJumpPlayer()
        model.currentTime = 50
        server.anotherDevice(at: elsewhere, minutesAgo: 5)
        if network == .lost {
            server.refusesReads = true
            server.refusesWrites = true
        }
        server.holdsNextWrite = network == .slowWrite
        var starts: [Double] = []
        let hearing = model.playbackStarts.sink { starts.append(model.currentTime) }
        defer { hearing.cancel() }

        await model.play(from: 30, caller: "witness")
        await eventually("it plays") { model.isPlaying }
        await Self.settles()
        #expect(starts == [30] && model.currentTime == 30, "it began at \(starts), stands at \(model.currentTime)")
        server.letTheWriteLand()
        await eventually("the server has answered and holds the place tapped", within: .seconds(20)) {
            model.startSourceResolved && server.position == 30
        }
        await Self.settles()
        #expect(model.isPlaying && model.currentTime == 30, "the answer took the title to \(model.currentTime)")
    }

    /// A server that keeps places, and a player for its title of two minutes.
    private static func atAServer(_ folder: OwnFolder) throws -> (AdoptionWindowTests.Server, PlayerViewModel) {
        let file = try folder.write(SilentAudio.wav(seconds: 60), to: "part.wav")
        let server = AdoptionWindowTests.Server(file: file.path)
        server.itemId = "chosen-\(UUID().uuidString)"
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.answerInOwnSettings()
        model.takesTheSession = {}
        model.foreignClaim = { (nil, nil) }
        model.syncQueue = SyncQueue(storage: SyncQueueRowStorage(database: OwnDatabase.make()))
        return (server, model)
    }

    /// Lets the clock pass a moment, so that what comes next is later.
    private static func passes(_ moment: Double) async {
        while Date().timeIntervalSince1970 * 1000 <= moment + 1 { await Task.yield() }
    }

    @Test("what another device writes after the tap takes the title there once the network is back, also when a skip key was pressed since",
          arguments: [false, true])
    func anotherDeviceAfterTheTap(aSkipSince: Bool) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let (server, model) = try Self.atAServer(folder)
        defer { model.stop() }
        var isBack = false
        model.reconcilePause = { _ in
            await eventually("the case brings the network back") { isBack }
            server.refusesReads = false
            server.refusesWrites = false
        }
        await model.load(item: server.detail(position: 50, lastUpdate: RestoreAsksFirstTests.ago(60)))
        try #require(model.startSourceResolved, "the precondition: the start is answered")
        model.player = HeldJumpPlayer()
        server.refusesReads = true
        server.refusesWrites = true
        var starts: [Double] = []
        let hearing = model.playbackStarts.sink { starts.append(model.currentTime) }
        defer { hearing.cancel() }

        await model.play(from: 30, caller: "witness")
        await eventually("it plays") { model.isPlaying }
        #expect(starts == [30], "it began at \(starts)")
        await Self.passes(model.ownStandMs ?? 0)
        server.anotherDevice(at: 80, minutesAgo: 0)
        await Self.passes(server.lastUpdate)
        if aSkipSince {
            await model.seek(to: 45, by: .skip)
            #expect(model.currentTime == 45, "the precondition: the skip landed")
        }
        isBack = true
        await eventually("the title goes to the other device's place", within: .seconds(20)) {
            model.startSourceResolved && (80.0..<100).contains(model.currentTime)
        }
        await Self.settles()
        #expect((80.0..<100).contains(model.currentTime), "it stands at \(model.currentTime)")
        #expect(server.position >= 80 && server.writes.allSatisfy { $0 >= 80 }, "the other device's place is gone: \(server.writes)")
    }

    /// The server took the pause and dates it after the tap; until its reply
    /// comes the player does not know that this entry is its own.
    @Test("a place tapped while the write of the pause is on its way stays: the server is asked only after that write")
    func theWriteOfThePauseIsOnItsWay() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let (server, model) = try Self.atAServer(folder)
        defer {
            server.letTheWriteLand()
            model.stop()
        }
        await model.load(item: server.detail(position: 50, lastUpdate: RestoreAsksFirstTests.ago(60)))
        try #require(model.startSourceResolved, "the precondition: the start is answered")
        model.player = HeldJumpPlayer()
        model.isPlaying = true
        model.currentTime = 58
        server.holdsNextReply = true
        model.pause()
        await eventually("the server has taken the pause") { server.holdsAWrite }
        try #require(server.position == 58 && server.holdsAWrite, "the precondition: the pause is written and its reply waits")
        server.lastUpdate = Date().timeIntervalSince1970 * 1000 + 5_000
        var starts: [Double] = []
        let hearing = model.playbackStarts.sink { starts.append(model.currentTime) }
        defer { hearing.cancel() }

        await model.play(from: 30, caller: "witness")
        await eventually("it plays") { model.isPlaying }
        await Self.settles()
        #expect(starts == [30] && model.currentTime == 30, "it began at \(starts), stands at \(model.currentTime)")
        server.letTheWriteLand()
        await eventually("the server holds the place tapped") { model.startSourceResolved && server.position == 30 }
        await Self.settles()
        #expect(model.isPlaying && model.currentTime == 30, "the answer took the title to \(model.currentTime)")
    }

    // MARK: A tap while a start waits already

    @Test("a place tapped while a press on play waits for another jump keeps its word: an older place of another device does not take the title away")
    func aTapWhileAPressWaits() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let (server, model) = try Self.atAServer(folder)
        let engine = HeldJumpPlayer()
        defer {
            model.stop()
            engine.letItLand()
        }
        await model.load(item: server.detail(position: 50, lastUpdate: RestoreAsksFirstTests.ago(60)))
        model.player = engine
        server.anotherDevice(at: 80, minutesAgo: 5)
        server.refusesReads = true
        server.refusesWrites = true
        model.reconcilePause = { _ in
            server.refusesReads = false
            server.refusesWrites = false
        }
        var starts: [Double] = []
        let hearing = model.playbackStarts.sink { starts.append(model.currentTime) }
        defer { hearing.cancel() }
        engine.holdNextJump()
        _ = Task { await model.seek(to: 55, by: .skip) }
        await eventually("the skip is on its way") { model.personsJump != nil && model._testJumps }
        let press = Task { await model.playWithServerCheck(caller: "witness") }
        await eventually("the press waits") { model.waitsOnTheStream }

        await model.play(from: 30, caller: "witness")
        await press.value
        await eventually("the server has answered and holds the place tapped", within: .seconds(20)) { model.startSourceResolved && server.position == 30 }
        await Self.settles()
        #expect(starts == [30], "it began at \(starts)")
        #expect(model.isPlaying && model.currentTime == 30, "it stands at \(model.currentTime)")
    }

    /// The press has waited for the server as long as it does, and waits for
    /// a skip that began meanwhile; then the place is tapped.
    @Test("a place tapped while a press has gone on to wait for a skip keeps its word too: the late answer with an older place moves nothing")
    func aTapInTheSecondWait() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let (server, model) = try Self.atAServer(folder)
        let engine = HeldJumpPlayer()
        defer {
            server.letTheAnswerArrive()
            model.stop()
            engine.letItLand()
        }
        await model.load(item: server.detail(position: 50, lastUpdate: RestoreAsksFirstTests.ago(60)))
        try #require(model.startSourceResolved, "the precondition: the start is answered")
        model.player = engine
        server.anotherDevice(at: 80, minutesAgo: 5)
        server.holdsNextAnswer = true
        var starts: [Double] = []
        let hearing = model.playbackStarts.sink { starts.append(model.currentTime) }
        defer { hearing.cancel() }
        let press = Task { await model.playWithServerCheck(caller: "witness") }
        try #require(await eventually("the server is asked") { server.holdsAnAnswer })
        engine.holdNextJump()
        _ = Task { await model.seek(to: 55, by: .skip) }
        await eventually("the skip is on its way") { model.personsJump != nil && model._testJumps }
        try #require(!model.waitsOnTheStream, "the precondition: the press still waits for the server")
        try #require(await eventually("the press waits for the skip") { model.waitsOnTheStream })

        await model.play(from: 30, caller: "witness")
        await press.value
        try #require(starts == [30] && server.holdsAnAnswer, "the precondition: it began at \(starts), and the answer is still on its way")
        server.letTheAnswerArrive()
        await eventually("the server has answered") { model.startSourceResolved }
        await Self.settles()
        #expect(model.isPlaying && model.currentTime == 30, "it stands at \(model.currentTime)")
        await eventually("the server holds the place tapped") { server.position == 30 }
    }

    @Test("a place tapped late in the wait for another has its own time to land", arguments: Way.allCases)
    func aLateTapHasItsOwnTime(_ way: Way) async throws {
        try await Self.with(way) { rig in
            rig.model.jumpWaitLimit = .seconds(3)
            let clock = ContinuousClock()
            _ = try await rig.tapsAndWaits(30)
            let began = clock.now
            rig.engine.holdNextJump()
            _ = rig.taps(45)
            // Past the limit of the first, before that of the second.
            await holds(within: .milliseconds(3_500)) { rig.model.sourceHint != nil }
            if clock.now - began > .seconds(5) { try Test.cancel("not measured: this machine was too slow for the two limits") }
            #expect(rig.model.sourceHint == nil && rig.starts.isEmpty, "it gave up after the time of the first")
            rig.engine.letItLand()
            await eventually("it plays") { rig.model.isPlaying }
            await Self.settles()
            #expect(rig.starts == [45] && rig.model.currentTime == 45, "it began at \(rig.starts), stands at \(rig.model.currentTime)")
        }
    }

    /// Opens nothing yet: a host, its coordinator, and where every title
    /// that plays there begins.
    private static func inAnotherTitle(at stand: Double, _ body: (TitleHost, PlayerCoordinator, String, () -> [Double]) async throws -> Void) async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let coordinator = host.coordinator(), id = "chosen-\(UUID().uuidString)"
        defer { coordinator.viewModel?.stop() }
        ListeningStore.record(id, position: stand, duration: 60, atMs: Date().timeIntervalSince1970 * 1000)
        var starts: [Double] = [], hearing: [AnyCancellable] = []
        coordinator.$viewModel.compactMap { $0 }.sink { model in
            model.playbackStarts.sink { [weak model] in starts.append(model?.currentTime ?? -1) }.store(in: &hearing)
        }.store(in: &hearing)
        try await Reachability.$assumed.withValue(true) { try await body(host, coordinator, id, { starts.map { $0.rounded() } }) }
    }

    /// The title stands at ten, or at its end, where it starts over.
    @Test("a place in another title: the title opens and begins there, not at the place it was left at", .needsAudio, arguments: [10.0, 60])
    func inAnotherTitle(stand: Double) async throws {
        try await Self.inAnotherTitle(at: stand) { _, coordinator, id, starts in
            await coordinator.open(item: TitleHost.item(id), thenSeekTo: 42)
            let model = try #require(coordinator.viewModel, "nothing opened")
            #expect(model.isPlaying && (42.0..<55).contains(model.currentTime), "it stands at \(model.currentTime)")
            #expect(starts() == [42], "it began at \(starts())")
        }
    }

    @Test("a place tapped while its title is still opening is where the title begins", .needsAudio)
    func whileItsTitleOpens() async throws {
        try await Self.inAnotherTitle(at: 10) { host, coordinator, id, starts in
            host.holds = [id]
            let opening = Task { await coordinator.open(item: TitleHost.item(id)) }
            await eventually("the title is on its way") { host.asked == [id] }
            await coordinator.open(item: TitleHost.item(id), thenSeekTo: 42)
            host.release(id)
            await opening.value
            #expect(starts() == [42], "it began at \(starts())")
        }
    }

    @Test("a place whose open was refused is forgotten: the title opened later begins where it was left", .needsAudio)
    func aRefusedOpenLeavesNoPlace() async throws {
        try await Self.inAnotherTitle(at: 10) { _, coordinator, id, starts in
            await Reachability.$assumed.withValue(false) {
                await coordinator.open(item: TitleHost.item(id), thenSeekTo: 42)
            }
            try #require(coordinator.viewModel == nil, "the precondition: the open was refused")
            await coordinator.open(item: TitleHost.item(id))
            #expect(starts() == [10], "it began at \(starts())")
        }
    }
}
#endif
