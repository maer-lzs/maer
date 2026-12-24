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

/// A press on play while a jump of the person is on its way: every move a
/// start makes before it plays would end that jump, so the start waits for
/// it. The place left is not heard, not even when the jump never ends.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(3)))
struct PlayWaitsForTheJumpTests {
    /// What would move the player away from the jump.
    nonisolated enum Mover: CaseIterable, Sendable {
        /// The title stands at its end, and a play starts it over.
        case startOverAtTheEnd
        /// Another device left a later stand in the store.
        case laterStand
        /// Another device claims the title at its place.
        case claim
    }

    /// A paused title of sixty seconds, on an engine that holds one jump.
    @MainActor
    private final class Rig {
        let id = "rss:waits-\(UUID().uuidString):ep"
        let engine = HeldJumpPlayer()
        let model: PlayerViewModel
        let file: URL
        /// The file the load queued, before the engine took its place.
        private(set) var loaded: AVPlayerItem?
        private let folder: OwnFolder
        private var hearing: [AnyCancellable] = []
        private(set) var starts = 0
        /// What the player showed as a wait, in order.
        private(set) var waits: [Bool] = []

        init() throws {
            let folder = try OwnFolder()
            self.folder = folder
            file = try folder.write(SilentAudio.wav(seconds: 60), to: "here.wav")
            model = PlayerViewModel(provider: FailedLoadTests.MovingSource(), localTracks: { _ in [:] }, isOnline: { true },
                                    stats: OwnStats.make())
            model.answerInOwnSettings()
            model.takesTheSession = {}
            model.foreignClaim = { (nil, nil) }
        }

        func title(_ id: String) -> LibraryItemDetail {
            LibraryItemDetail(
                id: id,
                media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil,
                                        tracks: [ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: file.path, metadata: nil)]),
                userMediaProgress: nil)
        }

        /// `real` keeps the player the load built.
        func load(real: Bool) async throws {
            await model.load(item: title(id))
            loaded = try #require(model.player?.currentItem, "the precondition: the title is loaded")
            if !real { model.player = engine }
            model.currentTime = 10
            hearing = [model.playbackStarts.sink { [weak self] in self?.starts += 1 },
                       model.$waitsOnTheStream.dropFirst().removeDuplicates().sink { [weak self] in self?.waits.append($0) }]
        }

        func set(_ mover: Mover) {
            let nowMs = Date().timeIntervalSince1970 * 1000
            switch mover {
            case .startOverAtTheEnd:
                model.currentTime = 60
            case .laterStand:
                ListeningStore.record(id, position: 45, duration: 60, atMs: nowMs)
            case .claim:
                let claim = PlaybackClaim(deviceId: "another-device", itemId: id, t: nowMs, position: 45)
                model.foreignClaim = { (claim, Date().timeIntervalSince1970 * 1000) }
            }
        }

        /// The person jumps, and the engine holds the jump.
        func jumps(to place: Double) async throws -> Task<Void, Never> {
            engine.holdNextJump()
            let jump = Task { await model.seek(to: place) }
            for _ in 0..<100_000 where model.personsJump == nil { await Task.yield() }
            try #require(model.personsJump != nil && model._testJumps, "the precondition: the jump waits")
            return jump
        }

        /// A press on play, up to the wait it shows.
        func presses() async -> Task<Void, Never> {
            let press = Task { await model.playWithServerCheck(caller: "witness") }
            for _ in 0..<10_000 where !model.waitsOnTheStream && starts == 0 { await Task.yield() }
            return press
        }

        func end() {
            model.stop()
            engine.letItLand()
            folder.remove()
        }
    }

    private static func with(real: Bool = false, _ body: (Rig) async throws -> Void) async throws {
        let rig = try Rig()
        defer { rig.end() }
        try await rig.load(real: real)
        try await body(rig)
    }

    // MARK: The three moves of a start

    @Test("a play waits for the jump on its way, shows the wait and plays there, whatever else names a place", arguments: Mover.allCases)
    func thePlayWaits(_ mover: Mover) async throws {
        try await Self.with { rig in
            rig.set(mover)
            let before = rig.model.currentTime
            let jump = try await rig.jumps(to: 30)
            let press = await rig.presses()
            #expect(await !TaskWait.ends(press, within: 0.5), "the play did not wait")
            #expect(rig.starts == 0 && !rig.model.isPlaying && rig.model.currentTime == before,
                    "it plays at \(rig.model.currentTime) before the jump landed")
            #expect(rig.waits == [true], "the player shows no wait: \(rig.waits)")
            rig.engine.letItLand()
            await jump.value
            await press.value
            #expect(rig.model.currentTime == 30, "the jump is lost, the title stands at \(rig.model.currentTime)")
            #expect(rig.model.isPlaying && rig.starts == 1, "\(rig.starts) starts")
            #expect(!rig.model.startsOverUnheard, "the title starts over")
            #expect(rig.waits == [true, false], "the wait stays shown: \(rig.waits)")
        }
    }

    @Test("a jump that never ends: past the limit nothing sounds, the sentence is said, and the place is not moved", arguments: Mover.allCases)
    func aJumpThatNeverEnds(_ mover: Mover) async throws {
        try await Self.with { rig in
            rig.model.jumpWaitLimit = .milliseconds(100)
            rig.set(mover)
            let before = rig.model.currentTime
            let jump = try await rig.jumps(to: 30)
            let press = await rig.presses()
            await press.value
            #expect(rig.starts == 0 && !rig.model.isPlaying, "the place left is heard")
            #expect(rig.model.currentTime == before, "the title moved to \(rig.model.currentTime)")
            #expect(rig.model.sourceHint == .cannotPlay(String(localized: "Could not load. Tap play to try again.")),
                    "\(String(describing: rig.model.sourceHint))")
            #expect(!rig.model.waitsOnTheStream, "the wait stays shown")
            // It comes back after all: the title stands there, and is silent.
            rig.engine.letItLand()
            await jump.value
            #expect(rig.model.currentTime == 30 && !rig.model.isPlaying && rig.starts == 0, "it stands at \(rig.model.currentTime)")
        }
    }

    @Test("a jump that begins while the server is asked is waited for as well")
    func aJumpDuringTheQuestion() async throws {
        try await Self.with { rig in
            rig.set(.startOverAtTheEnd)
            rig.engine.holdNextJump()
            var jump: Task<Void, Never>?
            // The claim is read last before the server is asked.
            rig.model.foreignClaim = { [weak model = rig.model] in
                jump = Task { await model?.seek(to: 30) }
                return (nil, nil)
            }
            let press = await rig.presses()
            #expect(await !TaskWait.ends(press, within: 0.5), "the play did not wait")
            #expect(rig.starts == 0 && rig.model.currentTime == 60, "it plays at \(rig.model.currentTime) before the jump landed")
            rig.engine.letItLand()
            try await TaskWait.required(jump, "the jump")
            await press.value
            #expect(rig.model.currentTime == 30 && rig.model.isPlaying && rig.starts == 1, "it stands at \(rig.model.currentTime)")
        }
    }

    /// A silent player follows another device's later stand; not while a
    /// jump of the person is on its way.
    @Test("another device's stand that arrives while a jump waits does not end the jump, and is offered again")
    func aStandThatArrives() async throws {
        try await Self.with { rig in
            let own = rig.model.ownStandMs
            let jump = try await rig.jumps(to: 30)
            rig.set(.laterStand)
            rig.model.followStoredStand()
            for _ in 0..<1_000 { await Task.yield() }
            #expect(rig.model.currentTime == 10, "the title went to \(rig.model.currentTime) before the jump landed")
            #expect(rig.model.ownStandMs == own, "the stand counts as taken")
            rig.engine.letItLand()
            await jump.value
            #expect(rig.model.currentTime == 30)
        }
    }

    // MARK: A queue that goes under the jump, or holds nothing

    nonisolated enum Replaced: CaseIterable, Sendable { case bySoundReset, afterAFailure }

    @Test("a queue built anew under a waiting jump plays where the jump goes, not at the place before it", .needsAudio, arguments: Replaced.allCases)
    func aQueueBuiltAnewUnderTheJump(_ replaced: Replaced) async throws {
        try await Self.with { rig in
            let jump = try await rig.jumps(to: 30)
            var press: Task<Void, Never>?
            switch replaced {
            case .bySoundReset:
                press = await rig.presses()
                rig.model.handleMediaServicesReset()
            case .afterAFailure:
                rig.model.isPlaying = true
                NotificationCenter.default.post(name: .AVPlayerItemFailedToPlayToEndTime, object: rig.loaded)
            }
            await eventually("the queue is built anew") { rig.model.player !== rig.engine }
            rig.engine.letItLand()
            await jump.value
            // may be nil: only the first case presses play
            await press?.value
            await eventually("the queue stands at the jump") {
                (30.0..<45).contains(rig.model.player?.currentItem?.status == .readyToPlay ? rig.model.player?.currentTime().seconds ?? 0 : 0)
            }
            #expect(rig.model.isPlaying && (30.0..<45).contains(rig.model.currentTime), "the title stands at \(rig.model.currentTime)")
        }
    }

    /// What the system does, for whoever reads the log; no case leans on it.
    @Test("Measurement: whether a player without an item gives a jump back", arguments: [false, true])
    func aJumpWithoutAnItem(emptied: Bool) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let file = try folder.write(SilentAudio.wav(seconds: 60), to: "here.wav")
        let player = AVQueuePlayer(items: emptied ? [AVPlayerItem(url: file)] : [])
        player.removeAllItems()
        try #require(player.currentItem == nil, "the precondition: the player holds no item")
        let jump = Task { _ = await player.seek(to: CMTime(seconds: 30, preferredTimescale: 1000)) }
        let comesBack = await TaskWait.ends(jump, within: 3)
        print("JUMPWITHOUTITEM ios=\(ProcessInfo.processInfo.operatingSystemVersionString) emptied=\(emptied) comes_back_within_3s=\(comesBack)")
    }

    @Test("a jump to the end of a title that ran out comes back, and the next play starts it over", .needsAudio)
    func aJumpAfterTheQueueRanOut() async throws {
        try await Self.with(real: true) { rig in
            rig.model.jumpWaitLimit = .seconds(1)
            rig.model.player?.removeAllItems()
            rig.model.currentTime = 60
            let jump = Task { await rig.model.seek(to: 60) }
            #expect(await TaskWait.ends(jump, within: 2), "the jump waits for a player without an item")
            await rig.model.playWithServerCheck(caller: "witness")
            await eventually("the queue is built anew") { rig.model._testQueuedTracks() == [0] }
            #expect(rig.starts == 1 && rig.model.isPlaying && rig.model.currentTime < 20, "it stands at \(rig.model.currentTime)")
        }
    }

    @Test("a jump inside a file that failed to load comes back, and the next play builds the queue there", .needsAudio)
    func aJumpAfterALoadFailure() async throws {
        try await Self.with(real: true) { rig in
            rig.model.jumpWaitLimit = .seconds(1)
            rig.model._testLoadFails(at: 0)
            try #require(rig.model.player?.currentItem == nil, "the precondition: the failure emptied the queue")
            let jump = Task { await rig.model.seek(to: 30) }
            #expect(await TaskWait.ends(jump, within: 2), "the jump waits for a player without an item")
            await rig.model.playWithServerCheck(caller: "witness")
            await eventually("the queue plays at the jump") {
                (30.0..<45).contains(rig.model.player?.currentItem?.status == .readyToPlay ? rig.model.player?.currentTime().seconds ?? 0 : 0)
            }
            #expect(rig.starts == 1 && rig.model.isPlaying && rig.model.currentTime >= 30, "it stands at \(rig.model.currentTime)")
        }
    }

    // MARK: A host gone silent

    /// The player itself holds the jump here, over a place it does not have.
    @Test("past the limit of a jump in a stream gone silent the title stands at the jump and keeps it, and the next play begins there", .needsAudio)
    func theNextPressAfterTheLimit() async throws {
        let host = try StreamAccessTests.ExpiringHost(seconds: 3_600, bytesPerSecond: 400_000)
        try await host.start()
        defer { host.stop() }
        let id = "rss:silent-\(UUID().uuidString):ep"
        let model = PlayerViewModel(provider: StreamAccessTests.ExpiringSource(host), localTracks: { _ in [:] }, isOnline: { true },
                                    stats: OwnStats.make())
        defer { model.stop() }
        model.answerInOwnSettings()
        model.foreignClaim = { (nil, nil) }
        model.jumpWaitLimit = .milliseconds(100)
        await model.load(item: LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(metadata: nil, duration: 3_600, chapters: nil,
                                    tracks: [ABSAudioTrack(index: 0, startOffset: 0, duration: 3_600, contentUrl: "/part-0.wav", metadata: nil)]),
            userMediaProgress: nil))
        await model._testPlansSettled()
        model.play(caller: "witness")
        await eventually("the stream plays") { (model.player?.currentTime().seconds ?? 0) > 0.5 }
        // Cut just before, iOS 27 gave a jump back at once.
        host.fallSilent(cutting: false)
        model.pause()
        var starts = 0
        let hearing = model.playbackStarts.sink { starts += 1 }
        defer { hearing.cancel() }
        let jump = Task { await model.seek(to: 2_800) }
        for _ in 0..<100_000 where model.personsJump == nil { await Task.yield() }
        await model.playWithServerCheck(caller: "witness")
        if starts > 0, model.currentTime >= 2_800 {
            try Test.cancel("not measured on \(ProcessInfo.processInfo.operatingSystemVersionString): the player gave the jump back at once")
        }
        #expect(starts == 0, "the place left is heard")
        #expect(!model.isPlaying)
        #expect(await TaskWait.ends(jump, within: 5), "the jump still waits in the silent stream")
        #expect(model.currentTime == 2_800, "the title shows \(model.currentTime)")
        await eventually("the device keeps the jump") { ListeningStore.position(id) == 2_800 }
        // From here on no clock may name the place before.
        var lowest = model.currentTime
        let shown = model.clock.$time.sink { lowest = min(lowest, $0) }
        defer { shown.cancel() }
        await model.clockCalled(at: .zero).value
        host.answersAgain()
        await model.playWithServerCheck(caller: "witness")
        await eventually("it plays on from the jump", within: .seconds(20)) { (model.player?.currentTime().seconds ?? 0) > 2_800.5 }
        #expect(starts == 1 && model.isPlaying)
        #expect(lowest >= 2_800, "the title showed \(lowest) on the way")
    }

    // MARK: What comes meanwhile

    @Test("a pause while the play waits wins: the title stands at the jump and is silent")
    func aPauseMeanwhile() async throws {
        try await Self.with { rig in
            let jump = try await rig.jumps(to: 30)
            let press = await rig.presses()
            rig.model.pause()
            rig.engine.letItLand()
            await jump.value
            await press.value
            #expect(rig.starts == 0 && !rig.model.isPlaying, "it plays after the pause")
            #expect(rig.model.currentTime == 30)
        }
    }

    @Test("a second press while the play waits is the same start, also after a pause between them", arguments: [false, true])
    func aSecondPress(afterAPause: Bool) async throws {
        try await Self.with { rig in
            let jump = try await rig.jumps(to: 30)
            let press = await rig.presses()
            if afterAPause { rig.model.pause() }
            let second = await rig.presses()
            rig.engine.letItLand()
            await jump.value
            await press.value
            await second.value
            #expect(rig.starts == 1 && rig.model.isPlaying && rig.model.currentTime == 30, "\(rig.starts) starts at \(rig.model.currentTime)")
        }
    }

    @Test("a stop while the play waits ends the wait at once, and nothing plays")
    func aStopMeanwhile() async throws {
        try await Self.with { rig in
            _ = try await rig.jumps(to: 30)
            let press = await rig.presses()
            rig.model.stop()
            #expect(await TaskWait.ends(press, within: 2), "the start waits on for a title that was left")
            #expect(rig.starts == 0 && !rig.model.isPlaying)
        }
    }

    @Test("another title while the play waits: the start before plays nothing, and the new title starts without the old jump")
    func anotherTitleMeanwhile() async throws {
        try await Self.with { rig in
            _ = try await rig.jumps(to: 30)
            let press = await rig.presses()
            let other = "rss:other-\(UUID().uuidString):ep"
            await rig.model.load(item: rig.title(other))
            #expect(await TaskWait.ends(press, within: 2), "the start waits on for a title that was left")
            #expect(rig.starts == 0 && !rig.model.isPlaying, "the start before plays the other title")
            let next = Task { await rig.model.playWithServerCheck(caller: "witness") }
            #expect(await TaskWait.ends(next, within: 5), "the new title waits for the jump of the one before")
            #expect(rig.starts == 1 && rig.model.isPlaying && rig.model.item?.id == other)
        }
    }

    @Test("without a jump on its way a play waits for none, also right after one that landed", arguments: [false, true])
    func withoutAJump(afterOne: Bool) async throws {
        try await Self.with { rig in
            if afterOne { await rig.model.seek(to: 30) }
            try #require(rig.model.personsJump == nil, "the precondition: no jump is on its way")
            // A start that waited could not play within no time.
            rig.model.jumpWaitLimit = .zero
            await rig.model.playWithServerCheck(caller: "witness")
            #expect(rig.model.isPlaying && rig.starts == 1 && rig.model.currentTime == (afterOne ? 30 : 10))
            #expect(rig.waits.isEmpty, "a wait was shown: \(rig.waits)")
        }
    }

    // MARK: A jump that is refused

    /// A title of six parts at a host with a sign-in, paused in the first;
    /// the parts behind the third are asked for only by a jump there.
    private static func inParts(_ host: StreamAccessTests.ExpiringHost, _ id: String, from source: StreamAccessTests.ExpiringSource? = nil,
                                at place: Double? = nil) async throws -> PlayerViewModel {
        let model = PlayerViewModel(provider: source ?? StreamAccessTests.ExpiringSource(host), localTracks: { _ in [:] }, isOnline: { true },
                                    stats: OwnStats.make())
        model.answerInOwnSettings()
        model.takesTheSession = {}
        model.foreignClaim = { (nil, nil) }
        await model.load(item: LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(metadata: nil, duration: 3_600, chapters: nil,
                                    tracks: (0..<6).map { ABSAudioTrack(index: $0, startOffset: Double($0) * 600, duration: 600,
                                                                        contentUrl: "/part-\($0).wav", metadata: nil) }),
            userMediaProgress: place.map { MediaProgress(currentTime: $0, duration: 3_600, progress: nil, isFinished: false,
                                                         lastUpdate: Date().timeIntervalSince1970 * 1000) }))
        await model._testPlansSettled()
        return model
    }

    @Test("a refused jump says its sentence, nothing sounds at the place left, and another device's stand is still there for the next play")
    func aRefusedJump() async throws {
        let host = try StreamAccessTests.ExpiringHost(seconds: 600, bytesPerSecond: 400_000)
        try await host.start()
        let id = "rss:refused-\(UUID().uuidString):ep"
        let model = try await Self.inParts(host, id)
        defer { model.stop() }
        try #require(model._testQueuedTracks().first == 0, "the precondition: the first part is loaded")
        model.currentTime = 100
        ListeningStore.record(id, position: 300, duration: 3_600, atMs: Date().timeIntervalSince1970 * 1000)
        var starts = 0
        let hearing = model.playbackStarts.sink { starts += 1 }
        defer { hearing.cancel() }
        // Nobody answers for the part any more.
        host.stop()
        let jump = Task { await model.seek(to: 2_500) }
        for _ in 0..<100_000 where model.personsJump == nil { await Task.yield() }
        try #require(model.personsJump != nil, "the precondition: the jump waits")
        await model.playWithServerCheck(caller: "witness")
        await jump.value
        #expect(starts == 0 && !model.isPlaying && model.currentTime == 100, "it plays at \(model.currentTime)")
        #expect(model.sourceHint != nil, "nothing says why it does not play")
        #expect(model.storedStandTarget() == 300, "the other device's stand is lost")
    }

    // MARK: A queue that ran out

    /// Plays a title whose queue ran out at its end, as a tap on a chapter
    /// does: the jump begins, and the play follows in the same step.
    @Test("a chapter tapped after the end plays there, not from the front", arguments: [false, true])
    func aChapterAfterTheEnd(throughTheCheck: Bool) async throws {
        let host = try StreamAccessTests.ExpiringHost(seconds: 600, bytesPerSecond: 400_000)
        try await host.start()
        defer { host.stop() }
        let model = try await Self.inParts(host, "waits-\(UUID().uuidString)")
        defer { model.stop() }
        model.player?.removeAllItems()
        model.currentTime = 3_600
        let jump = Task { await model.seek(to: 2_500) }
        if throughTheCheck {
            for _ in 0..<100_000 where model.personsJump == nil { await Task.yield() }
            try #require(model.personsJump != nil, "the precondition: the jump waits")
            await model.playWithServerCheck(caller: "witness")
        } else {
            model.play(caller: "witness")
        }
        await jump.value
        for _ in 0..<1_000 { await Task.yield() }
        #expect(model.currentTime >= 2_500 && model._testQueuedTracks().first == 4,
                "the title stands at \(model.currentTime) in \(model._testQueuedTracks())")
        #expect(model.isPlaying && !model.startsOverUnheard)
    }

    @Test("a chapter tapped after the end whose stream never answers: past the limit nothing says it plays")
    func aChapterAfterTheEndThatNeverComes() async throws {
        let host = try StreamAccessTests.ExpiringHost(seconds: 600, bytesPerSecond: 400_000)
        try await host.start()
        let model = try await Self.inParts(host, "waits-\(UUID().uuidString)")
        defer { model.stop() }
        model.jumpWaitLimit = .milliseconds(100)
        model.player?.removeAllItems()
        model.currentTime = 3_600
        model.isFinished = true
        host.fallSilent()
        let jump = Task { await model.seek(to: 2_500) }
        model.play(caller: "witness")
        await eventually("nothing says it plays", within: .seconds(5)) { !model.isPlaying }
        #expect(model.personsJump != nil, "not measured: the jump ended before the limit")
        #expect(model.currentTime == 3_600 && model._testQueuedTracks().isEmpty, "the title moved to \(model.currentTime)")
        #expect(model.isFinished && !model.startsOverUnheard, "nothing was heard, and the title is not finished any more")
        #expect(model.sourceHint == .cannotPlay(String(localized: "Could not load. Tap play to try again.")),
                "\(String(describing: model.sourceHint))")
        model.stop()
        host.stop()
        await jump.value
    }

    /// The sign-in was renewed since, so the last part is asked for anew.
    @Test("a jump inside the last part of a title that ran out, past the limit and refused in the end: the next play starts the title over")
    func aRefusedJumpInTheLastPart() async throws {
        let host = try StreamAccessTests.ExpiringHost(seconds: 600, bytesPerSecond: 400_000)
        try await host.start()
        ServerHeaders._testEndAskLimit = 1
        defer { host.stop(); ServerHeaders._testEndAskLimit = nil }
        let source = StreamAccessTests.ExpiringSource(host)
        let model = try await Self.inParts(host, "waits-\(UUID().uuidString)", from: source, at: 3_500)
        defer { model.stop() }
        try #require(model._testQueuedTracks() == [5], "the precondition: the last part is loaded")
        model.jumpWaitLimit = .milliseconds(100)
        model.player?.removeAllItems()
        model.currentTime = 3_600
        host.expire(to: "a2")
        source.access = "a2"
        host.fallSilent()
        var starts = 0
        let hearing = model.playbackStarts.sink { starts += 1 }
        defer { hearing.cancel() }
        let jump = Task { await model.seek(to: 3_300) }
        for _ in 0..<100_000 where model.personsJump == nil { await Task.yield() }
        try #require(model.personsJump != nil, "the precondition: the jump waits")
        await model.playWithServerCheck(caller: "witness")
        #expect(starts == 0 && model.personsJump != nil, "the play did not end at its limit")
        await jump.value
        #expect(model.currentTime == 3_600, "the refused jump moved the title to \(model.currentTime)")
        host.answersAgain()
        await model.playWithServerCheck(caller: "witness")
        await eventually("the title starts over") { model._testQueuedTracks().first == 0 }
        #expect(starts == 1 && model.isPlaying && model.currentTime < 20, "it stands at \(model.currentTime)")
    }
}
#endif
