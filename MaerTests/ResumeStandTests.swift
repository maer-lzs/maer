// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Playing on after a pause: the stand in the local store moves the player
/// only when it is stamped after the player's own stand
/// (`SyncRules.storedStand`, `PlayerViewModel.storedStandTarget`).
@Suite(.ownStores)
struct ResumeStandTests {

    @Test("the rule: a state next to one's own moves nothing, an older one never, a newer one does, before the first listen the freshest")
    func theRule() {
        let own = 1_000_000.0
        #expect(SyncRules.storedStand(position: 101, atMs: own + 5_000, ownStandMs: own, currentTime: 100) == .same)
        #expect(SyncRules.storedStand(position: 20, atMs: own - 60_000, ownStandMs: own, currentTime: 100) == .older)
        #expect(SyncRules.storedStand(position: 20, atMs: own, ownStandMs: own, currentTime: 100) == .older,
                "a stand stamped at the own moment is the own one")
        #expect(SyncRules.storedStand(position: 20, atMs: own + 1, ownStandMs: own, currentTime: 100) == .newer)
        #expect(SyncRules.storedStand(position: 20, atMs: 1, ownStandMs: nil, currentTime: 100) == .newer,
                "before the player listened, the freshest stand starts it")
    }

    @Test("through the real player: after the pause an older state in the store leaves the player alone", .needsAudio)
    func anOlderStandKeepsThePlayer() async throws {
        let ticks = TickWorkTests()
        let file = try ticks.tone(seconds: 12)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "rss:resume-\(UUID().uuidString):ep"
        let model = PlayerViewModel(provider: TrackFileSizeTests.SizedProvider(original: false),
                                    localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: TrackFileSizeTests.book(id, path: file.path, size: 1, seconds: 12))
        model.isPlaying = true
        model.currentTime = 9
        model.pause()
        let paused = try #require(model.ownStandMs, "the precondition: the pause is the player's own stand")
        ListeningStore.record(id, position: 3, duration: 12, atMs: paused - 60_000)
        #expect(ListeningStore.mark(id)?.position == 3, "the precondition: the older stand is in the store")
        #expect(model.storedStandTarget() == nil, "an older stand moved the player back")
        model.stop()
    }

    @Test("through the real player: a state that another device wrote after the pause moves the player", .needsAudio)
    func aNewerStandMovesThePlayer() async throws {
        let ticks = TickWorkTests()
        let file = try ticks.tone(seconds: 12)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "rss:resume-\(UUID().uuidString):ep"
        let model = PlayerViewModel(provider: TrackFileSizeTests.SizedProvider(original: false),
                                    localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: TrackFileSizeTests.book(id, path: file.path, size: 1, seconds: 12))
        model.isPlaying = true
        model.currentTime = 9
        model.pause()
        let paused = try #require(model.ownStandMs, "the precondition: the pause is the player's own stand")
        ListeningStore.record(id, position: 3, duration: 12, atMs: paused + 1_000)
        #expect(model.storedStandTarget() == 3, "the other device's later stand did not move the player")
        #expect(model.ownStandMs == paused + 1_000, "the taken stand is the player's stand from now on")
        model.stop()
    }

    @Test("through the real player: a pause on a silent device is no state of its own, the other's state moves it afterwards", .needsAudio)
    func aSilentPauseIsNoOwnStand() async throws {
        let ticks = TickWorkTests()
        let file = try ticks.tone(seconds: 12)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "rss:resume-\(UUID().uuidString):ep"
        let model = PlayerViewModel(provider: TrackFileSizeTests.SizedProvider(original: false),
                                    localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: TrackFileSizeTests.book(id, path: file.path, size: 1, seconds: 12))
        model.currentTime = 9
        #expect(!model.isPlaying, "the precondition: the device only holds the item")
        model.pause()
        #expect(model.ownStandMs == nil, "a pause on a silent device made its stand its own")
        ListeningStore.record(id, position: 3, duration: 12, atMs: Date().timeIntervalSince1970 * 1000 - 60_000)
        #expect(model.storedStandTarget() == 3, "the other device's stand from a minute ago did not move it")
        model.stop()
    }

    @Test("the release after a pause carries only the state of a running piece")
    func aSilentReleaseCarriesNoPosition() {
        #expect(PlaybackClaimRules.releasePosition(wasPlaying: true, currentTime: 42) == 42)
        #expect(PlaybackClaimRules.releasePosition(wasPlaying: false, currentTime: 42) == nil)
    }

    /// The position the release carries is held by the rule above and by
    /// `PlayerViewWiresFenceTests`.
    @Test("a pause of a running piece writes its stand under the player's own stamp, a pause of a silent one writes none", .needsAudio)
    func thePauseAsksTheReleaseRule() async throws {
        let file = try TickWorkTests().tone(seconds: 12)
        defer { try? FileManager.default.removeItem(at: file) }
        for plays in [true, false] {
            let id = "rss:pause-\(UUID().uuidString):ep"
            let model = PlayerViewModel(provider: TrackFileSizeTests.SizedProvider(original: false),
                                        localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            await model.load(item: TrackFileSizeTests.book(id, path: file.path, size: 1, seconds: 12))
            await model.seek(to: 9, userInitiated: false)
            model.isPlaying = plays
            let before = ListeningStore.mark(id)?.updatedAtMs
            model.pause()
            if plays {
                #expect(ListeningStore.mark(id)?.updatedAtMs == model.ownStandMs && model.ownStandMs != nil, "the stand in the store is not the player's own")
                #expect(abs((ListeningStore.mark(id)?.position ?? 0) - 9) < 1)
            } else {
                #expect(model.ownStandMs == nil && ListeningStore.mark(id)?.updatedAtMs == before, "a pause wrote a stand nobody heard")
            }
            model.stop()
        }
    }

    @Test("Playing on keeps the player's own stand over an older one and starts at a newer one", .needsAudio,
          arguments: [(-60_000.0, 9.0), (1_000.0, 3.0)])
    func playingOnAsksTheRule(stampedMsAfterThePause: Double, startsAt: Double) async throws {
        let file = try TickWorkTests().tone(seconds: 12)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "rss:play-on-\(UUID().uuidString):ep"
        let model = PlayerViewModel(provider: TrackFileSizeTests.SizedProvider(original: false),
                                    localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: TrackFileSizeTests.book(id, path: file.path, size: 1, seconds: 12))
        await model.seek(to: 9, userInitiated: false)
        model.isPlaying = true
        model.pause()
        let paused = try #require(model.ownStandMs, "the precondition: the pause is the player's own stand")
        ListeningStore.record(id, position: 3, duration: 12, atMs: paused + stampedMsAfterThePause)
        await model.playWithServerCheck(caller: "witness")
        #expect(abs(model.currentTime - startsAt) < 2, "playing on started at \(model.currentTime)")
        model.stop()
    }

    /// The calls of `play` in one text: on any receiver, whatever its name
    /// (a model called otherwise used to pass), and a bare call inside the
    /// player's own files. The text is stripped of comments first.
    static func playCalls(in text: String, playerFile: Bool) -> Int {
        let onAny = try! NSRegularExpression(pattern: #"[A-Za-z_][A-Za-z0-9_]*\??\.play\((?:caller:[^)]*)?\)"#)
        let bare = try! NSRegularExpression(pattern: #"(?<!func )(?<![A-Za-z0-9_.])play\((?:caller:[^)]*)?\)"#)
        let range = NSRange(text.startIndex..., in: text)
        var count = onAny.numberOfMatches(in: text, range: range)
        if playerFile { count += bare.numberOfMatches(in: text, range: range) }
        return count
    }

    /// Every call of `play` in the sources, by file.
    static func playCalls() -> [String: Int] {
        var out: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceTexts(in: ["Sources"]) {
            let count = playCalls(in: SyncContractFenceTests.stripped(file.text),
                                  playerFile: file.name.hasPrefix("PlayerViewModel"))
            if count > 0 { out[file.name] = count }
        }
        return out
    }

    @Test("two devices: resuming through the sync starts at the later state of the other device", .needsAudio)
    func playingOnStartsAtTheLaterStand() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "resume-remote-\(UUID().uuidString)"
        let server = SharedServer(file: file.path, position: 5)
        let first = try await Self.device(server, id)
        let second = try await Self.device(server, id)
        try await Self.playAndPause(first, to: 25, server)
        try await Self.playAndPause(second, to: 45, server)
        Self.asOwnStore(first, id)
        await first.playWithServerCheck(caller: "remote play")
        #expect(first.currentTime == 45, "playing on started at the old stand: \(first.currentTime)")
        first.stop()
        second.stop()
    }

    @Test("the plan: pause, stop, background, interruption and a way back to a file left out write only an owed state, own actions always")
    func onlyAnOwedStandIsWritten() {
        let owing = SyncPlanTests.state()
        var idle = owing
        idle.owesStand = false
        #expect(owing.owesStand, "the precondition: a state owes its stand unless told otherwise")
        for origin in SyncOrigin.allCases {
            let held = SyncRules.plan(origin: origin, state: idle).gate == .noOwnStand
            #expect(held == origin.needsOwnStand, "\(origin) on a device that owes no stand")
            #expect(SyncRules.plan(origin: origin, state: owing).gate != .noOwnStand, "\(origin) on a device that owes its stand")
        }
        #expect(Set(SyncOrigin.allCases.filter(\.needsOwnStand)) == [.pause, .stop, .background, .interruption, .wentBack])
    }

    @Test("the plan: the timer of a device that owes no stand writes, queues and asks nothing, however far its place lies from the last written one")
    func theTimerWithoutSoundWritesNothing() {
        for state in SyncPlanTests.allStates {
            var idle = state
            idle.owesStand = false
            let gate = SyncRules.plan(origin: .tick, state: idle).gate
            #expect(gate == .belowThreshold || gate == .unresolvedStart, "\(gate) in \(idle)")
        }
        #expect(SyncRules.plan(origin: .tick, state: SyncPlanTests.state()).gate == .write, "a device that plays writes by the timer")
    }

    @Test("a silent device that follows another device's stand never writes it over a later one, by no tick", .heldTrack)
    func theFollowedStandIsNotWritten() async throws {
        let id = "resume-follow-\(UUID().uuidString)"
        let server = SharedServer(file: try HeldTrack.address(), position: 5)
        let silent = try await Self.device(server, id)
        defer { silent.stop() }
        // The jump of `followStoredStand`, then the other device plays on.
        await silent.seek(to: 25, userInitiated: false)
        try #require(silent.currentTime == 25 && !silent.isPlaying, "the precondition: the device followed without a sound")
        try await server.updateProgress(itemId: id, currentTime: 45, duration: 60, isFinished: false)
        let writes = server.writes
        for _ in 0..<3 { await silent.syncProgress(.tick) }
        #expect(server.writes == writes, "the timer wrote \(server.writes - writes) times without a sound")
        #expect(server.position == 45, "the place of the playing device was overwritten: \(server.position)")
    }

    /// A progress server two players share, as two devices share one.
    final class SharedServer: AudioProvider {
        let file: String
        var position: Double
        var lastUpdate: Double
        var writes = 0
        init(file: String, position: Double) {
            self.file = file
            self.position = position
            self.lastUpdate = Date().timeIntervalSince1970 * 1000 - 600_000
        }
        var providerId: String { "shared" }
        var keepsMarksOnDevice: Bool { false }
        var capabilities: ProviderCapabilities { [.progressSync] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            LibraryItemDetail(
                id: itemId,
                media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: [
                    ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: file, metadata: nil),
                ]),
                userMediaProgress: MediaProgress(currentTime: position, duration: 60, progress: nil,
                                                 isFinished: false, lastUpdate: lastUpdate))
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? {
            contentPath.hasPrefix("http") ? URL(string: contentPath) : URL(fileURLWithPath: contentPath)
        }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            writes += 1
            position = currentTime
            lastUpdate = max(Date().timeIntervalSince1970 * 1000, lastUpdate + 1)
        }
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// A device that opened the title from the shared server and asked it.
    private static func device(_ server: SharedServer, _ id: String) async throws -> PlayerViewModel {
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        #expect(model.startSourceResolved, "the precondition: the server answered the start")
        return model
    }

    /// The device plays to `position` and pauses; returns once the pause is written.
    private static func playAndPause(_ model: PlayerViewModel, to position: Double, _ server: SharedServer) async throws {
        // The player itself jumps: a time set past it is written back by its
        // next tick, which under load came after the pause (seen on 18.6).
        await model.seek(to: position, userInitiated: false)
        let before = server.writes
        model.isPlaying = true
        model.pause()
        for _ in 0..<100 where server.writes == before { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(server.writes == before + 1, "the precondition: the pause wrote its stand")
    }

    /// Both players share this process's one store, where each device has
    /// its own: before a device asks the server, the store holds the stand
    /// that device last pushed, or the echo guard reads the other one's.
    private static func asOwnStore(_ model: PlayerViewModel, _ id: String) {
        ListeningStore.noteFlushed(id, position: model.lastSyncedTime, atMs: Date().timeIntervalSince1970 * 1000)
    }

    @Test("two devices: a silent device goes to the background and is stopped, the playing one does not jump back afterwards", .needsAudio)
    func aSilentDeviceDoesNotPullThePlayingOneBack() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "resume-two-\(UUID().uuidString)"
        let server = SharedServer(file: file.path, position: 5)
        let playing = try await Self.device(server, id)
        let silent = try await Self.device(server, id)
        try await Self.playAndPause(playing, to: 25, server)
        let writes = server.writes
        await silent.syncProgress(.background)
        silent.stop()
        // The silent device's stop round has ended: a write of its old stand
        // would stand now.
        try await TaskWait.required(silent.stopRound, "the stop's round")
        #expect(server.writes == writes && server.position == 25, "the silent device wrote its old stand: \(server.position)")
        Self.asOwnStore(playing, id)
        await playing.reconcileWithServer()
        #expect(playing.currentTime == 25, "the playing device jumped back to \(playing.currentTime)")
        playing.stop()
    }

    @Test("an interruption while listening writes the state the device owes", .heldTrack, .needsAudio)
    func anInterruptionWritesTheOwedStand() async throws {
        let id = "resume-call-\(UUID().uuidString)"
        // Held: a tick of a real file writes its own place over the one set here.
        let server = SharedServer(file: try HeldTrack.address(), position: 5)
        let model = try await Self.device(server, id)
        defer { model.stop() }
        let before = server.writes
        model.isPlaying = true
        model.currentTime = 25
        // Told to this model alone: every live player hears the notification.
        model.handleInterruption(began: true, shouldResume: false)
        for _ in 0..<100 where server.writes == before { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(!model.isPlaying, "the precondition: the interruption halted the player")
        #expect(server.writes == before + 1 && server.position == 25, "the interruption lost the stand: \(server.position)")
    }

    @Test("two devices: if the other really plays on, the first jumps to its state afterwards", .needsAudio)
    func aRealSwitchStillMoves() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "resume-switch-\(UUID().uuidString)"
        let server = SharedServer(file: file.path, position: 5)
        let first = try await Self.device(server, id)
        let second = try await Self.device(server, id)
        try await Self.playAndPause(first, to: 25, server)
        try await Self.playAndPause(second, to: 45, server)
        Self.asOwnStore(first, id)
        await first.reconcileWithServer()
        #expect(first.currentTime == 45, "the device did not take the other one's later stand: \(first.currentTime)")
        first.stop()
        second.stop()
    }
}
#endif
