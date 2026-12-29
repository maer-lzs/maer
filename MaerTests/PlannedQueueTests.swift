// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import AVFoundation
@testable import Maer

/// How far planned tracks may join a playing queue.
struct QueueAppendTests {
    @Test("appending: up to the last track, up to before a held load error, not at all after a halt")
    func theEnd() {
        #expect(QueueAppend.end(trackCount: 5, heldAt: nil, failureNoted: false) == 5)
        #expect(QueueAppend.end(trackCount: 5, heldAt: 3, failureNoted: false) == 3)
        #expect(QueueAppend.end(trackCount: 5, heldAt: 3, failureNoted: true) == 0)
        #expect(QueueAppend.end(trackCount: 5, heldAt: nil, failureNoted: true) == 0)
        #expect(QueueAppend.end(trackCount: 5, heldAt: 9, failureNoted: false) == 5)
        #expect(QueueAppend.end(trackCount: 5, heldAt: -1, failureNoted: false) == 0)
    }
}

/// The queue of a title whose tracks need plans (a source with a sign-in):
/// nothing joins it behind a held load failure, every rebuild after a load
/// failure asks the plan of its track anew, and a queue that ran out
/// waiting for a plan goes on or stops with a hint.
@Suite(.serialized)
@MainActor
struct PlannedQueueTests {
    typealias Host = HeaderRedirectMeasureTests.RecordingHost

    /// The asks of a host for the end of a track's redirects, by path.
    static func asks(_ host: Host, _ path: String) -> Int {
        host.recorded.filter { $0.contains(path) && $0.contains("range: bytes=0-0") }.count
    }

    /// The requests of a host for a track's stream, by path.
    static func streamed(_ host: Host, _ path: String) -> Int {
        host.recorded.filter { $0.contains(path) && !$0.contains("range: bytes=0-0") }.count
    }

    /// A title of tracks at these addresses, each a second long if nothing
    /// else is said.
    func title(_ addresses: [String], seconds given: [Double]? = nil, id: String = "planned-\(UUID().uuidString)") -> LibraryItemDetail {
        let seconds = given ?? addresses.map { _ in 1 }
        return LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(metadata: nil, duration: seconds.reduce(0, +), chapters: nil,
                                    tracks: addresses.enumerated().map { index, address in
                                        ABSAudioTrack(index: index, startOffset: seconds.prefix(index).reduce(0, +), duration: seconds[index],
                                                      contentUrl: address, metadata: nil)
                                    }),
            userMediaProgress: nil)
    }

    func host(delay: Double = 0, seconds: Int = 1) async throws -> Host {
        let host = try Host(body: try ShortSound.tone(seconds: seconds), contentType: "audio/x-caf", delay: delay)
        try await host.start()
        return host
    }

    func model(host: String = "127.0.0.1", elsewhere: [String: String]? = [:], files: [Int: URL] = [:]) -> PlayerViewModel {
        PlayerViewModel(provider: ServerHeadersWayTests.HostBoundProvider(host: host, elsewhere: elsewhere),
                        localTracks: { _ in files }, isOnline: { true }, stats: OwnStats.make())
    }

    private func waitFor(_ condition: () -> Bool, seconds: Double = 15) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// Tracks 0 to 2 at a quick host, 3 to 5 at one whose answers take a
    /// second, or as long as the case says.
    func sixTracks(slowSeconds: Double = 1) async throws -> (quick: Host, slow: Host, title: LibraryItemDetail) {
        let quick = try await host()
        let slow = try await host(delay: slowSeconds)
        let addresses = (0..<6).map { "http://127.0.0.1:\($0 < 3 ? quick.port : slow.port)/track-\($0).caf" }
        return (quick, slow, title(addresses))
    }

    @Test("the settling of the plans returns only after the plans at a slow host have landed and joined the queue")
    func theSettlingWaitsForTheSlowPlans() async throws {
        let (quick, slow, title) = try await sixTracks()
        defer { quick.stop(); slow.stop() }
        let model = model()
        await model.load(item: title)
        await model._testPlansSettled()
        try #require(model._testQueuedTracks() == [0, 1, 2], "the precondition: the start queued its window")
        let began = Date()
        model._testPlanWindow(from: 2)
        await model._testPlansSettled()
        let waited = Date().timeIntervalSince(began)
        // The slow host answers after a second.
        #expect(waited >= 0.9, "the settling returned after \(waited) s, before the slow host answered")
        #expect(model._testQueuedTracks() == [0, 1, 2, 3, 4], "the plans of 3 and 4 had not joined: \(model._testQueuedTracks())")
        model.stop()
    }

    @Test("after a stop the settling of the plans returns at once, though plans were on their way")
    func theSettlingAfterAStopReturnsAtOnce() async throws {
        // The host answers after half a minute and an ask gives up after ten
        // seconds (`ServerHeaders.endAskLimit`): whoever waited for one is
        // not back within five.
        let (quick, slow, title) = try await sixTracks(slowSeconds: 30)
        defer { quick.stop(); slow.stop() }
        let model = model()
        await model.load(item: title)
        await waitFor { model._testQueuedTracks() == [0, 1, 2] }
        try #require(model._testQueuedTracks() == [0, 1, 2], "the precondition: the start queued its window")
        model._testPlanWindow(from: 2)
        model.stop()
        let settling = Task { await model._testPlansSettled() }
        #expect(await TaskWait.ends(settling, within: 5), "the settling waited for plans a stop had ended")
    }

    @Test("plan first: tracks behind a load error that were already in the queue go with it, and a plan landing later appends nothing behind it")
    func aPlanThatLandsBeforeTheHeldFailureLeavesNothingBehindIt() async throws {
        let (quick, slow, title) = try await sixTracks()
        defer { quick.stop(); slow.stop() }
        let model = model()
        await model.load(item: title)
        await model._testPlansSettled()
        try #require(model._testQueuedTracks() == [0, 1, 2], "the precondition: the start queued its window")
        model._testPlanWindow(from: 2)
        await model._testPlansSettled()
        try #require(model._testQueuedTracks() == [0, 1, 2, 3, 4], "the precondition: the plans of 3 and 4 landed and joined")
        model._testHoldAhead(at: 3, then: .none)
        #expect(model._testQueuedTracks() == [0, 1, 2], "the held failure left tracks behind it")
        // The plan of track 5 lands after the failure is held.
        model._testPlanWindow(from: 3)
        await model._testPlansSettled()
        try #require(Self.asks(slow, "/track-5.") == 1, "the precondition: track 5 was asked")
        #expect(model._testQueuedTracks() == [0, 1, 2], "a plan that landed later joined behind the held failure: \(model._testQueuedTracks())")
        model.stop()
    }

    @Test("load error first: a plan that lands after the held load error appends nothing, and playback holds before it",
          .needsAudio)
    func aPlanThatLandsAfterTheHeldFailureLeavesNothingBehindIt() async throws {
        let (quick, slow, title) = try await sixTracks()
        defer { quick.stop(); slow.stop() }
        let model = model()
        await model.load(item: title)
        await model._testPlansSettled()
        try #require(model._testQueuedTracks() == [0, 1, 2], "the precondition: the start queued its window")
        model._testHoldAhead(at: 3, then: .none)
        // The plans of 3 and 4 are asked after the failure is held; they go
        // out side by side, so either may reach the host first.
        model._testPlanWindow(from: 2)
        await model._testPlansSettled()
        try #require(Self.asks(slow, "/track-3.") == 1 && Self.asks(slow, "/track-4.") == 1,
                     "the precondition: tracks 3 and 4 were asked")
        #expect(model._testQueuedTracks() == [0, 1, 2], "a plan that landed after the held failure joined behind it: \(model._testQueuedTracks())")
        model.player?.volume = 0
        model.play()
        await waitFor { model.sourceHint?.kind == .loadFailed }
        #expect(model.sourceHint?.kind == .loadFailed, "playback did not stop at the held failure")
        #expect(model.currentTime == 3, "playback stopped at \(model.currentTime) s, not at the start of the held track")
        #expect(!model.isPlaying)
        let behind = (3..<6).map { Self.streamed(slow, "/track-\($0).") }
        #expect(behind == [0, 0, 0], "a track at or behind the held failure was streamed: \(behind)")
        model.stop()
    }

    @Test("a load error of the running track rebuilds and asks the plan of the track anew")
    func aFailureOfThePlayingTrackAsksItsPlanAnew() async throws {
        let (quick, slow, title) = try await sixTracks()
        defer { quick.stop(); slow.stop() }
        let model = model()
        await model.load(item: title)
        await waitFor { model._testQueuedTracks() == [0, 1, 2] }
        try #require(Self.asks(quick, "/track-0.") == 1, "the precondition: the start asked track 0 once")
        model._testFailPlaying()
        await waitFor { Self.asks(quick, "/track-0.") == 2 }
        #expect(Self.asks(quick, "/track-0.") == 2, "the rebuild after the failure built from the plan of before")
        await waitFor { model._testQueuedTracks().first == 0 }
        #expect(model._testQueuedTracks().first == 0, "the rebuild built no queue at the failed track")
        model.stop()
    }

    @Test("a jump made while a failed track is asked again holds: the rebuilt queue starts there")
    func aJumpDuringTheRebuildHolds() async throws {
        let slow = try await host(delay: 1.5)
        defer { slow.stop() }
        let model = model()
        defer { model.stop() }
        await model.load(item: title(["http://127.0.0.1:\(slow.port)/track-0.caf"]))
        let failed = try #require(model.player, "the precondition: the load built a player")
        model._testFailPlaying()
        await model.seek(to: 0.8, userInitiated: false)
        try #require(model.player === failed, "the precondition: the jump came before the rebuild")
        await waitFor { model.player !== failed }
        try #require(model.player !== failed, "the precondition: the queue was built anew")
        await waitFor { (model.player?.currentTime().seconds ?? 0) > 0.7 }
        let place = model.player?.currentTime().seconds ?? 0
        #expect(place > 0.7, "the queue starts at \(place) s, before the jump")
    }

    /// The word of a file the queue left out comes while the running file is
    /// asked again: playback goes back to the file left out, and the answer
    /// of the later file must not put its own queue over that.
    @Test("a rebuild that waits gives way when playback goes back to a file it had left out", .needsAudio)
    func aRebuildGivesWayToTheFileLeftOut() async throws {
        let slow = try await host(delay: 1.5)
        defer { slow.stop() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("left-out-\(UUID().uuidString).caf")
        try HeaderRedirectMeasureTests.tone().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = model()
        let words = FailedLoadTests.HeldWords()
        words.hold(on: model)
        await model.load(item: title([file.absoluteString, "file:///nowhere/\(UUID().uuidString).caf",
                                      "http://127.0.0.1:\(slow.port)/track-2.caf"]))
        defer { model.stop() }
        await waitFor { !words.isEmpty && model._testQueuedTracks().last == 2 }
        while let first = model._testQueuedTracks().first, first != 2 { model.player?.advanceToNextItem() }
        await eventually("the clock finds the queue in file 2", within: .seconds(15)) {
            await model.clockCalled(at: .zero).value
            return model.placeTrackIndex == 2
        }
        try #require(!words.isEmpty && model.placeTrackIndex == 2, "the precondition: file 1 failed, and the queue stands in file 2")
        let asked = Self.asks(slow, "/track-2.")
        model._testFailPlaying()
        await waitFor { Self.asks(slow, "/track-2.") > asked }
        try #require(Self.asks(slow, "/track-2.") > asked, "the precondition: file 2 is asked again")
        words.release()
        try #require(model.placeTrackIndex == 1, "the precondition: playback went back to file 1")
        await model._testPlansSettled()
        for _ in 0..<20 { await Task { @MainActor in }.value }
        #expect(model._testQueuedTracks().isEmpty, "the late answer built the queue at \(model._testQueuedTracks())")
        #expect(model.placeTrackIndex == 1 && model.sourceHint?.kind == .loadFailed, "the file left out is left out again")
    }

    /// The model of six tracks standing at half a second of track 0 and
    /// playing. Their source has no sign-in: a failure with one asks for a
    /// renewed access first, and that way decides in the book's order.
    private func playingTheFirstTrack(_ title: LibraryItemDetail) async throws -> PlayerViewModel {
        let model = model(host: "a-source-without-these-tracks")
        await model.load(item: title)
        try #require(model._testQueuedTracks() == Array(0..<6), "the precondition: the start queued all tracks")
        model.player?.volume = 0
        model.play()
        try #require(model.isPlaying, "the precondition: it plays")
        model.currentTime = 0.5
        return model
    }

    @Test("the running track and the next one cannot load, in either order: playback stops where it stood, that stand is written, and play builds anew there",
          arguments: [[0, 1], [1, 0]])
    func twoFailuresInARowMoveNothing(order: [Int]) async throws {
        let (quick, slow, title) = try await sixTracks()
        defer { quick.stop(); slow.stop() }
        let model = try await playingTheFirstTrack(title)
        // Heard for more than a moment: less would owe no stand.
        model.currentTime = 0.95
        // The queue has dropped the failed items before either failure is
        // told.
        model.player?.removeAllItems()
        for track in order { model._testLoadFails(at: track) }
        #expect(model.currentTime == 0.95, "the failure of the next track moved the place to \(model.currentTime) s")
        #expect(!model.isPlaying && model.sourceHint?.kind == .loadFailed, "playback did not stop with its hint")
        #expect(ListeningStore.position(title.id) == 0.95, "the stand written is \(ListeningStore.position(title.id) ?? -1) s")
        model.play()
        await waitFor { model._testQueuedTracks().first != nil }
        #expect(model._testQueuedTracks().first == 0, "play built the queue from track \(model._testQueuedTracks().first ?? -1)")
        model.stop()
    }

    @Test("the track before played to its end and left the queue, and the next one cannot load, whichever is told first: playback holds at the start of the next, with a hint",
          arguments: [true, false])
    func aFailureAfterTheRealEndHoldsAtTheNextTrack(endToldFirst: Bool) async throws {
        let (quick, slow, title) = try await sixTracks()
        defer { quick.stop(); slow.stop() }
        let model = try await playingTheFirstTrack(title)
        let ended = try #require(model.player?.currentItem)
        model.player?.removeAllItems()
        func tellTheEnd() { NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: ended) }
        if endToldFirst {
            tellTheEnd()
            await waitFor { model._testEndedTrack == 0 }
            model._testLoadFails(at: 1)
        } else {
            model._testLoadFails(at: 1)
            tellTheEnd()
        }
        await waitFor { !model.isPlaying }
        #expect(model.currentTime == 1, "playback stands at \(model.currentTime) s, not at the start of the failed track")
        #expect(!model.isPlaying && model.sourceHint?.kind == .loadFailed, "playback stands still without a hint")
        model.stop()
    }

    @Test("the end of a track was told, a jump goes back into it, and then it and the next one cannot load, in either order: the place stays",
          arguments: [[0, 1], [1, 0]])
    func aJumpBackTakesTheEndAway(order: [Int]) async throws {
        let (quick, slow, title) = try await sixTracks()
        defer { quick.stop(); slow.stop() }
        // Nothing plays: the place moves by the jump and the failures alone.
        let model = model(host: "a-source-without-these-tracks")
        defer { model.stop() }
        await model.load(item: title)
        let queue = try #require(model.player, "the precondition: the start built a queue")
        NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: queue.currentItem)
        await waitFor { model._testEndedTrack == 0 }
        try #require(model._testEndedTrack == 0, "the precondition: the end was told")
        await model.seek(to: 0.5, userInitiated: false)
        try #require(model.player === queue && model.currentTime == 0.5, "the precondition: the jump moved in the same queue")
        queue.removeAllItems()
        for track in order { model._testLoadFails(at: track) }
        #expect(model.currentTime == 0.5, "the end from before the jump moved the place to \(model.currentTime) s")
        #expect(model.sourceHint?.kind == .loadFailed, "playback did not stop with its hint")
    }

    @Test("a downloaded track behind the running one cannot be read, and the running one ends: playback goes on from the server, the book is not finished")
    func aHeldDownloadIsNoEndOfTheBook() async throws {
        let (quick, slow, title) = try await sixTracks()
        defer { quick.stop(); slow.stop() }
        let file = FileManager.default.temporaryDirectory.appending(path: "held-download-\(UUID().uuidString).caf")
        try HeaderRedirectMeasureTests.tone().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = model(host: "a-source-without-these-tracks", files: [1: file])
        await model.load(item: title)
        model.player?.volume = 0
        model.play()
        let ended = try #require(model.player?.currentItem)
        // The queue ends before the failed track, its last item is watched.
        model._testLoadFails(at: 1)
        try #require(model._testQueuedTracks() == [0], "the precondition: the queue ends before the failed track")
        model.player?.removeAllItems()
        NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: ended)
        // Paused, the book cannot play to its real end meanwhile.
        model.pause()
        await waitFor { model._testQueuedTracks().first == 1 }
        #expect(model._testQueuedTracks().first == 1, "playback did not go on from the server")
        for _ in 0..<20 { await Task.yield() }
        // The mark, not the place: the next tick takes the place back.
        let finished = model.isFinished
        #expect(!finished, "the end of one track ended the book")
        #expect(model.currentTime == 1, "playback stands at \(model.currentTime) s, not at the start of the held track")
        model.stop()
    }

    @Test("two downloaded tracks in a row cannot be read, the second while the first is on its way from the server: playback goes on from the server where it stood")
    func aLaterFailureDuringTheRebuildMovesNothing() async throws {
        let (quick, slow, title) = try await sixTracks()
        defer { quick.stop(); slow.stop() }
        let folder = FileManager.default.temporaryDirectory.appending(path: "two-downloads-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var files: [Int: URL] = [:]
        for track in 0...1 {
            files[track] = folder.appending(path: "\(track).caf")
            try HeaderRedirectMeasureTests.tone().write(to: try #require(files[track]))
        }
        let model = model(files: files)
        await model.load(item: title)
        await model._testPlansSettled()
        try #require(model._testQueuedTracks().starts(with: [0, 1]), "the precondition: the start queued the downloaded tracks")
        model.currentTime = 0.5
        // The rebuild asks the plan of the track at the server first; until
        // it lands the queue stands without the failed file.
        model._testLoadFails(at: 0)
        model.player?.removeAllItems()
        model._testLoadFails(at: 1)
        #expect(model.currentTime == 0.5, "the failure of the next track moved the place to \(model.currentTime) s")
        await waitFor { model._testQueuedTracks().first != nil }
        #expect(model._testQueuedTracks().first == 0, "the rebuild began at track \(model._testQueuedTracks().first ?? -1)")
        model.stop()
    }

    @Test("playback stopped at a failure, and then the access of a later track is renewed: the later track does not join and play")
    func aRenewedAccessAfterTheStopQueuesNothing() async throws {
        let (quick, slow, title) = try await sixTracks()
        defer { quick.stop(); slow.stop() }
        let model = try await playingTheFirstTrack(title)
        model._testLoadFails(at: 0)
        model._testQueueAgain(from: 1)
        await model._testPlansSettled()
        for _ in 0..<20 { await Task.yield() }
        #expect(model._testQueuedTracks().isEmpty, "tracks joined behind the failure: \(model._testQueuedTracks())")
        #expect(model.currentTime == 0.5, "the place moved to \(model.currentTime) s")
        model.stop()
    }

    @Test("a held load error that continues from the server rebuilds and asks the plan of the track anew")
    func aHeldFailureThatPlaysOnFromTheServerAsksItsPlanAnew() async throws {
        let (quick, slow, title) = try await sixTracks()
        defer { quick.stop(); slow.stop() }
        let model = model()
        await model.load(item: title)
        await waitFor { model._testQueuedTracks() == [0, 1, 2] }
        try #require(Self.asks(quick, "/track-1.") == 1, "the precondition: the start asked track 1 once")
        model._testHoldAhead(at: 1, then: .stream)
        model._testStopAtHeld()
        await waitFor { Self.asks(quick, "/track-1.") == 2 }
        #expect(Self.asks(quick, "/track-1.") == 2, "the rebuild at the held track built from the plan of before")
        await waitFor { model._testQueuedTracks().first == 1 }
        #expect(model._testQueuedTracks().first == 1, "the rebuild built no queue at the held track")
        model.stop()
    }

    @Test("a queue whose next track cannot be asked now holds with a notice instead of stopping at playing, and a later press on play asks anew",
          .needsAudio)
    func aDryQueueWhoseNextTrackCannotBeAskedStopsWithAHint() async throws {
        let quick = try await host()
        let origin = try await host()
        let other = try await host()
        defer { quick.stop(); origin.stop(); other.stop() }
        // Track 1 ends at another host, whose sign-in cannot be read now.
        origin.redirect(to: try #require(URL(string: "http://localhost:\(other.port)/end-1.caf")))
        let model = model(elsewhere: nil)
        await model.load(item: title(["http://127.0.0.1:\(quick.port)/track-0.caf",
                                      "http://127.0.0.1:\(origin.port)/start-1.caf"]))
        try #require(model.player != nil, "the precondition: the load built a player")
        await model._testPlansSettled()
        try #require(Self.asks(origin, "/start-1.") == 1, "the precondition: track 1 was asked and its plan landed")
        model.player?.volume = 0
        model.play()
        await waitFor { !model.isPlaying }
        #expect(!model.isPlaying, "the queue ran out and playback stands at playing")
        #expect(model.sourceHint?.kind == .cannotPlay, "the stop said nothing: \(String(describing: model.sourceHint))")
        #expect(model.currentTime == 1, "playback stopped at \(model.currentTime) s, not at the start of the track it waited for")
        #expect(!model.isFinished, "the title was marked finished at a track it could not ask")
        // A later play asks the plan anew, and stops again while it cannot be had.
        let before = Self.asks(origin, "/start-1.")
        model.sourceHint = nil
        model.play()
        await waitFor { Self.asks(origin, "/start-1.") > before }
        #expect(Self.asks(origin, "/start-1.") > before, "the later play did not ask the plan anew")
        await waitFor { !model.isPlaying && model.sourceHint != nil }
        #expect(!model.isPlaying, "the later play stands at playing without a queue")
        #expect(model.sourceHint?.kind == .cannotPlay)
        model.stop()
    }

    @Test("a song whose host does not answer for its stream is left out: the one behind it plays", .needsAudio)
    func aSongWithoutAnAnswerIsLeftOut() async throws {
        let quick = try await host()
        let long = try await host(seconds: 30)
        let gone = try await host()
        defer { quick.stop(); long.stop() }
        let port = gone.port
        gone.stop()
        let model = model()
        await model.load(item: title(["http://127.0.0.1:\(quick.port)/track-0.caf", "http://127.0.0.1:\(port)/track-1.caf",
                                      "http://127.0.0.1:\(long.port)/track-2.caf"], seconds: [1, 1, 30], id: "sub:album:\(UUID().uuidString)"))
        defer { model.stop() }
        try #require(model.isMusicItem && model._testQueuedTracks().first == 0, "the precondition: the first song is queued")
        model.player?.volume = 0
        model.play()
        await waitFor({ model._testQueuedTracks() == [2] || !model.isPlaying }, seconds: 30)
        #expect(model.isPlaying && model.placeTrackIndex == 2, "it stands at song \(model.placeTrackIndex), playing \(model.isPlaying)")
        #expect(model.sourceHint?.kind == .songSkipped, "the notice says \(String(describing: model.sourceHint?.kind))")
    }

    @Test("a queue waiting for the plan of the next track continues when it arrives",
          .needsAudio)
    func aDryQueueGoesOnWhenThePlanComes() async throws {
        let quick = try await host()
        // Long, so track 1 still plays when a busy machine looks at last.
        let slow = try await host(delay: 2, seconds: 30)
        defer { quick.stop(); slow.stop() }
        let model = model()
        await model.load(item: title(["http://127.0.0.1:\(quick.port)/track-0.caf",
                                      "http://127.0.0.1:\(slow.port)/track-1.caf"], seconds: [1, 30]))
        try #require(model._testQueuedTracks() == [0], "the precondition: the queue holds only the first track")
        model.player?.volume = 0
        model.play()
        await waitFor { model._testQueuedTracks() == [1] }
        #expect(model._testQueuedTracks() == [1], "the next track did not join: \(model._testQueuedTracks())")
        #expect(model.isPlaying, "playback stopped although the plan came")
        #expect(model.sourceHint == nil, "a hint came although the plan came: \(String(describing: model.sourceHint))")
        model.stop()
    }

    @Test("a track that the run-dry queue picks up in the same pass plays first; the halt before the track behind it comes at its end",
          .needsAudio)
    func aTrackThatJoinsBeforeAWaitingOnePlaysFirst() async throws {
        let quick = try await host()
        // Long enough to be looked at while it plays.
        let slow = try await host(delay: 2, seconds: 5)
        let origin = try await host()
        let other = try await host()
        defer { quick.stop(); slow.stop(); origin.stop(); other.stop() }
        // Track 2 ends at another host, whose sign-in cannot be read now.
        origin.redirect(to: try #require(URL(string: "http://localhost:\(other.port)/end-2.caf")))
        let model = model(elsewhere: nil)
        await model.load(item: title(["http://127.0.0.1:\(quick.port)/track-0.caf",
                                      "http://127.0.0.1:\(slow.port)/track-1.caf",
                                      "http://127.0.0.1:\(origin.port)/start-2.caf"], seconds: [1, 5, 1]))
        await waitFor { Self.asks(origin, "/start-2.") == 1 }
        try #require(Self.asks(origin, "/start-2.") == 1, "the precondition: track 2 was asked")
        try #require(model._testQueuedTracks() == [0], "the precondition: track 1 waits for its plan")
        model.player?.volume = 0
        model.play()
        await waitFor { model._testQueuedTracks().contains(1) }
        #expect(model._testQueuedTracks().contains(1), "track 1 did not join: \(model._testQueuedTracks())")
        #expect(model.isPlaying, "playback stopped as track 1 joined")
        #expect(model.currentTime < 6, "the position jumped over track 1 to \(model.currentTime) s")
        await waitFor({ !model.isPlaying }, seconds: 25)
        #expect(!model.isPlaying, "playback did not stop before track 2")
        #expect(model.sourceHint?.kind == .cannotPlay)
        #expect(model.currentTime == 6, "playback stopped at \(model.currentTime) s, not at the start of track 2")
        #expect(Self.streamed(slow, "/track-1.") > 0, "track 1 was never streamed")
        model.stop()
    }

    /// Tracks 1 to 7 at a host that holds every answer ten seconds, 0 and 8
    /// to 10 at a quick one; after the start's window and the one from
    /// track 3, four asks ahead hold every turn.
    func heldTurns() async throws -> (hold: Host, quick: Host, model: PlayerViewModel) {
        let hold = try await host(delay: 10)
        let quick = try await host()
        let model = model()
        await model.load(item: title((0..<11).map { "http://127.0.0.1:\($0 == 0 || $0 >= 8 ? quick.port : hold.port)/track-\($0).caf" }))
        try #require(model.player != nil, "the precondition: the load built a player")
        model._testPlanWindow(from: 3)
        return (hold, quick, model)
    }

    @Test("the track of a jump is asked at once, not behind the advance asks that hold all slots", .timeLimit(.minutes(1)))
    func aJumpIsNotAskedBehindTheAsksAhead() async throws {
        let (hold, quick, model) = try await heldTurns()
        defer { hold.stop(); quick.stop() }
        // Tracks 7 to 9 wait for a turn behind the held asks: track 8 stands
        // in the line and cannot ask until a held ask ends.
        model._testPlanWindow(from: 7)
        while !model._testWaitsForTurn(track: 8) { await Task.yield() }
        try #require(Self.asks(quick, "/track-8.") == 0, "the precondition: track 8 waits for its turn")
        // The held asks end after ten seconds, so a jump that is through
        // within five did not stand behind them. A track not asked yet.
        var began = Date()
        await model.seek(to: 10.5, userInitiated: false)
        var asked = Date().timeIntervalSince(began)
        #expect(asked < 5, "the jump's new ask waited for a turn: \(asked) s")
        #expect(Self.asks(quick, "/track-10.") == 1)
        #expect(PlannedQueueTests.playing(model) == "track-10.caf")
        // A track whose ask waits for its turn.
        began = Date()
        await model.seek(to: 8.5, userInitiated: false)
        asked = Date().timeIntervalSince(began)
        #expect(asked < 5, "the jump's track was asked behind the asks ahead: \(asked) s")
        #expect(Self.asks(quick, "/track-8.") == 1)
        #expect(PlannedQueueTests.playing(model) == "track-8.caf")
        model.stop()
    }

    /// A source whose sign-in is read for 127.0.0.1 and cannot be read
    /// elsewhere, nor for the paths locked meanwhile.
    final class LockingProvider: AudioProvider {
        var locked: Set<String> = []
        var providerId: String { "locking" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func streamAuthHeaders(forItemId itemId: String, to url: URL) -> [String: String]? {
            url.host == "127.0.0.1" && !locked.contains(url.path) ? ["Authorization": "Basic cGxhbjpwbGFu"] : nil
        }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw NSError(domain: "locking", code: 404) }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { URL(string: contentPath) }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    @Test("if the run-dry queue holds before a track that cannot be asked, and the track before it cannot be built, the position stands on the track before it",
          .needsAudio)
    func aDryQueueStopsAtTheTrackItWaitedFor() async throws {
        let quick = try await host()
        let slow = try await host(delay: 2)
        let origin = try await host()
        let other = try await host()
        defer { quick.stop(); slow.stop(); origin.stop(); other.stop() }
        // Track 2 ends at another host, whose sign-in cannot be read now.
        origin.redirect(to: try #require(URL(string: "http://localhost:\(other.port)/end-2.caf")))
        let provider = LockingProvider()
        let model = PlayerViewModel(provider: provider, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: title(["http://127.0.0.1:\(quick.port)/track-0.caf",
                                      "http://127.0.0.1:\(slow.port)/track-1.caf",
                                      "http://127.0.0.1:\(origin.port)/start-2.caf"]))
        await waitFor { Self.asks(origin, "/start-2.") == 1 }
        try #require(Self.asks(origin, "/start-2.") == 1, "the precondition: track 2 was asked")
        try #require(model._testQueuedTracks() == [0], "the precondition: track 1 waits for its plan")
        // The sign-in of track 1 cannot be read any more: it cannot be built.
        provider.locked.insert("/track-1.caf")
        model.player?.volume = 0
        model.play()
        await waitFor({ !model.isPlaying }, seconds: 15)
        #expect(!model.isPlaying, "the queue ran out and playback stands at playing")
        #expect(model.sourceHint?.kind == .cannotPlay)
        #expect(model.currentTime == 1, "playback stopped at \(model.currentTime) s, behind the track it waited for")
        model.stop()
    }

    @Test("a jump to a host that accepts the question about the end and never answers shows the waiting and builds nothing at the unknown address after the limit of the question")
    func aJumpToASilentHostShowsTheWaitAndEndsAtTheLimit() async throws {
        let quick = try await host()
        let silent = try await host(delay: 30)
        // The limit of the product is 10 s; the witness asks with 1 s.
        ServerHeaders._testEndAskLimit = 1
        defer { quick.stop(); silent.stop(); ServerHeaders._testEndAskLimit = nil }
        let model = model()
        await model.load(item: title(["http://127.0.0.1:\(quick.port)/track-0.caf",
                                      "http://127.0.0.1:\(silent.port)/track-1.caf"]))
        try #require(model.player != nil, "the precondition: the load built a player")
        let began = Date()
        let jump = Task { await model.seek(to: 1.5, userInitiated: false) }
        await waitFor { model.waitsOnTheStream }
        #expect(model.waitsOnTheStream, "the jump waits for its plan and shows nothing")
        await jump.value
        let waited = Date().timeIntervalSince(began)
        // The limit of the ask is 1 s here; the host answers after 30.
        #expect(waited >= 1 && waited < 10, "the jump waited \(waited) s, not the limit of the ask")
        #expect(PlannedQueueTests.playing(model) != "track-1.caf",
                "the jump built the track at an address whose end is unknown, with the headers")
        #expect(!model.waitsOnTheStream, "the wait still shows after the ask ended")
        model.stop()
    }

    @Test("if the sign-in of the next track is unreadable right now, the run-dry queue holds with a notice at its start",
          .needsAudio)
    func aDryQueueWhoseNextSignInCannotBeReadStops() async throws {
        let quick = try await host()
        let slow = try await host(delay: 2)
        defer { quick.stop(); slow.stop() }
        let provider = LockingProvider()
        let model = PlayerViewModel(provider: provider, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: title(["http://127.0.0.1:\(quick.port)/track-0.caf",
                                      "http://127.0.0.1:\(slow.port)/track-1.caf"]))
        try #require(model._testQueuedTracks() == [0], "the precondition: track 1 waits for its plan")
        // The sign-in of track 1 cannot be read any more.
        provider.locked.insert("/track-1.caf")
        model.player?.volume = 0
        model.play()
        await waitFor({ !model.isPlaying }, seconds: 15)
        #expect(!model.isPlaying, "the queue ran out and playback stands at playing")
        #expect(model.sourceHint?.kind == .cannotPlay, "the stop said nothing: \(String(describing: model.sourceHint))")
        #expect(model.currentTime == 1, "playback stopped at \(model.currentTime) s, not at the start of track 1")
        model.stop()
    }

    static func playing(_ model: PlayerViewModel) -> String? {
        (model.player?.currentItem?.asset as? AVURLAsset)?.url.lastPathComponent
    }
}
#endif
