// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import AVFoundation
import Combine
import Network
import os
@testable import Maer

/// A play after a load failure plays once the network is back, without a
/// restart of the app: the failed item is built anew at the position the
/// device holds, and the failure itself stops playback with a hint.
@MainActor
@Suite(.ownStores, .ownWidgetFiles)
struct FailedLoadTests {

    @Test("the rule: only the running item of the current queue stops; a play or the network rebuilds")
    func theRule() {
        #expect(FailedLoad.stopsPlayback(failedIndex: 0, currentIndex: 0, inCurrentQueue: true))
        #expect(!FailedLoad.stopsPlayback(failedIndex: 2, currentIndex: 0, inCurrentQueue: true))
        #expect(!FailedLoad.stopsPlayback(failedIndex: 0, currentIndex: 0, inCurrentQueue: false))
        #expect(FailedLoad.rebuildsBeforePlay(currentItemFailed: true, noted: false))
        #expect(FailedLoad.rebuildsBeforePlay(currentItemFailed: false, noted: true))
        #expect(!FailedLoad.rebuildsBeforePlay(currentItemFailed: false, noted: false))
        #expect(FailedLoad.rebuildsOnPathChange(noted: true, satisfied: true))
        #expect(!FailedLoad.rebuildsOnPathChange(noted: true, satisfied: false))
        #expect(!FailedLoad.rebuildsOnPathChange(noted: false, satisfied: true))
        #expect(FailedLoad.holdsAhead(failedIndex: 2, currentIndex: 0, inCurrentQueue: true, heldAt: nil))
        #expect(FailedLoad.holdsAhead(failedIndex: 1, currentIndex: 0, inCurrentQueue: true, heldAt: 2))
        #expect(!FailedLoad.holdsAhead(failedIndex: 3, currentIndex: 0, inCurrentQueue: true, heldAt: 2))
        #expect(!FailedLoad.holdsAhead(failedIndex: 0, currentIndex: 0, inCurrentQueue: true, heldAt: nil))
        #expect(!FailedLoad.holdsAhead(failedIndex: 2, currentIndex: 0, inCurrentQueue: false, heldAt: nil))
        func passed(_ failed: Int, heard: Bool = false, music: Bool = false, queued: Bool = true) -> Bool {
            FailedLoad.passedUnheard(failedIndex: failed, currentIndex: 2, inCurrentQueue: queued, heard: heard, isMusic: music)
        }
        #expect(passed(1), "the queue ran past it, nobody heard it")
        #expect(!passed(1, heard: true), "it played before it failed")
        #expect(!passed(1, music: true), "a song is no chapter, the next one plays on")
        #expect(!passed(1, queued: false), "a word from a queue already replaced")
        #expect(!passed(2) && !passed(3), "the running file and a later one have their own rules")
        #expect(FailedLoad.localFallback(fromLocalFile: true, retried: false, online: true) == .stream)
        #expect(FailedLoad.localFallback(fromLocalFile: true, retried: false, online: false) == .unavailable)
        #expect(FailedLoad.localFallback(fromLocalFile: true, retried: true, online: true) == .unavailable)
        #expect(FailedLoad.localFallback(fromLocalFile: false, retried: true, online: true) == .none,
                "a streamed track keeps the network rules after its attempt")
        #expect(FailedLoad.localFallback(fromLocalFile: false, retried: false, online: true) == .none)
        #expect(FailedLoad.localFallback(fromLocalFile: false, retried: false, online: false) == .none)
        #expect(FailedLoad.endHasPassed(position: 1.0026, duration: 1, lastTrackEnded: false), "waiting at the end of the track before")
        #expect(!FailedLoad.endHasPassed(position: 0.3, duration: 1, lastTrackEnded: false), "the track before still plays")
        #expect(FailedLoad.endHasPassed(position: nil, duration: nil, lastTrackEnded: true), "no item left after the real end")
        #expect(!FailedLoad.endHasPassed(position: nil, duration: nil, lastTrackEnded: false), "failed items left the queue empty")
        #expect(!FailedLoad.endHasPassed(position: 0.3, duration: .nan, lastTrackEnded: false), "a duration not known yet is no end")
        #expect(FailedLoad.atFiring(.stream, online: true) == .stream)
        #expect(FailedLoad.atFiring(.stream, online: false) == .unavailable, "the network went before the held point")
        #expect(FailedLoad.atFiring(.unavailable, online: true) == .unavailable)
        #expect(FailedLoad.atFiring(.none, online: false) == .none)
    }

    private func waitFor(_ condition: () -> Bool, seconds: Double = 15) async {
        await eventually("the player came to the expected state", within: .seconds(seconds)) { condition() }
    }

    @Test("a play after a load failure rebuilds the item at the held position, the failure stops with a hint")
    func aPlayAfterALoadFailureBuildsTheItemAnew() async throws {
        let id = "loadfail-\(UUID().uuidString)"
        let track = ABSAudioTrack(index: 0, startOffset: 0, duration: 600, contentUrl: "episode.mp3", metadata: nil)
        let detail = LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(metadata: nil, duration: 600, chapters: nil, tracks: [track]),
            userMediaProgress: MediaProgress(currentTime: 120, duration: 600, progress: 0.2,
                                             isFinished: false, lastUpdate: nil))
        let model = PlayerViewModel(provider: DeadAddressProvider(), stats: OwnStats.make())
        await model.load(item: detail)
        let held = model.currentTime
        #expect(held == 120, "the start is the held position: \(held)")
        // Taken before it fails: the queue drops a failed item, so its
        // status alone cannot say a rebuild is due, the noted mark does.
        let failed = try #require(model.player?.currentItem, "a queue was built")
        model.takesTheSession = {}
        model.play()

        await waitFor { model.sourceHint?.kind == .loadFailed }
        #expect(failed.status == .failed, "the precondition: the item failed to load")
        #expect(model.sourceHint?.kind == .loadFailed, "the failure says so")
        #expect(!model.isPlaying, "the failure stops playback instead of a silent stall")

        model.play()
        let rebuilt = try #require(model.player?.currentItem, "the play left a queue")
        #expect(rebuilt !== failed, "the play built the item anew")
        #expect(model.currentTime == held, "the rebuild keeps the held position: \(model.currentTime)")
        model.player?.pause()
    }

    /// A host that takes the connection and answers 500 only after a while,
    /// so the track fails late: after the track before it has ended.
    /// Unchecked because the listener and its connections are only touched
    /// on the listener's own queue after start.
    nonisolated final class SlowFailHost: @unchecked Sendable {
        private let listener: NWListener
        private let open = OpenConnections()
        private let delay: Double
        private(set) var port: UInt16 = 0

        private init(delay: Double) throws {
            self.delay = delay
            listener = try LoopbackListener.make()
        }

        static func start(delay: Double) async throws -> SlowFailHost {
            let host = try SlowFailHost(delay: delay)
            host.listener.newConnectionHandler = { [host] connection in host.serve(connection) }
            let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
                let once = OSAllocatedUnfairLock(initialState: false)
                host.listener.stateUpdateHandler = { [host] state in
                    let first = once.withLock { done in
                        let was = done
                        if case .ready = state { done = true } else if case .failed = state { done = true }
                        return !was && done
                    }
                    if first, case .ready = state { continuation.resume(returning: host.listener.port?.rawValue ?? 0) }
                    if first, case .failed(let error) = state { continuation.resume(throwing: error) }
                }
                host.listener.start(queue: .global())
            }
            host.port = port
            return host
        }

        func stop() {
            listener.cancel()
            open.end()
        }

        private func serve(_ connection: NWConnection) {
            open.hold(connection)
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [delay] _, _, _, _ in
                DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                    let answer = "HTTP/1.1 500 Internal Server Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }
    }

    private func tone(seconds: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loadfail-\(UUID().uuidString).caf")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = AVAudioFrameCount(44_100 * seconds)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        if let data = buffer.floatChannelData?[0] {
            for i in 0..<Int(frames) { data[i] = 0.1 * sinf(Float(i) * 0.05) }
        }
        try file.write(from: buffer)
        return url
    }

    @Test("a later file that cannot load stops at its start, the position does not jump over it", .needsAudio)
    func aLaterFailedTrackHoldsAtItsStart() async throws {
        let first = try tone(seconds: 1)
        let third = try tone(seconds: 1)
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: third)
        }
        let tracks = [
            ABSAudioTrack(index: 0, startOffset: 0, duration: 1, contentUrl: first.path, metadata: nil),
            ABSAudioTrack(index: 1, startOffset: 1, duration: 1, contentUrl: "second.mp3", metadata: nil),
            ABSAudioTrack(index: 2, startOffset: 2, duration: 1, contentUrl: third.path, metadata: nil),
        ]
        let detail = LibraryItemDetail(
            id: "loadfail-later-\(UUID().uuidString)",
            media: LibraryItemMedia(metadata: nil, duration: 3, chapters: nil, tracks: tracks),
            userMediaProgress: MediaProgress(currentTime: 0, duration: 3, progress: 0, isFinished: false, lastUpdate: nil))
        let model = PlayerViewModel(provider: MixedProvider(), stats: OwnStats.make())
        await model.load(item: detail)
        let queued = model.player?.items().count ?? 0
        #expect(queued == 3, "the precondition: all three files are queued")
        model.play()

        var furthest = 0.0
        await waitFor {
            furthest = max(furthest, model.currentTime)
            return model.sourceHint?.kind == .loadFailed
        }
        #expect(model.sourceHint?.kind == .loadFailed, "the later failure says so")
        #expect(!model.isPlaying, "playback stops at the failed file")
        #expect(abs(model.currentTime - 1) < 0.01, "the position is the start of the failed file: \(model.currentTime)")
        #expect(furthest < 2, "the position never reached the file behind it: \(furthest)")
        // The file before the failed one may still stand in the queue for a
        // moment after its end; what counts is that nothing behind it does.
        let left = (model.player?.items() ?? []).map { ($0.asset as? AVURLAsset)?.url.lastPathComponent ?? "?" }
        let behind = left.filter { $0 != first.lastPathComponent }
        #expect(behind.isEmpty, "nothing behind the failed file is left to play: \(behind)")

        model.play()
        let rebuilt = model.player?.items().count ?? 0
        #expect(rebuilt == 2, "the play builds the queue anew from the failed file: \(rebuilt)")
        #expect(abs(model.currentTime - 1) < 0.01, "the rebuild keeps the held position: \(model.currentTime)")
        model.player?.pause()
    }

    /// The other way the same failure is seen: the failed file is already
    /// the playing item, because the book starts at it. Which way a failure
    /// takes in the case above is up to the clock; here it is forced, and
    /// it must leave the same state: nothing behind the failed file waits.
    @Test("the failed file is already the running one: stop at its start, nothing behind it stays in the queue", .needsAudio)
    func aFailedPlayingTrackLeavesNothingBehind() async throws {
        let first = try tone(seconds: 1)
        let third = try tone(seconds: 1)
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: third)
        }
        let tracks = [
            ABSAudioTrack(index: 0, startOffset: 0, duration: 1, contentUrl: first.path, metadata: nil),
            ABSAudioTrack(index: 1, startOffset: 1, duration: 1, contentUrl: "second.mp3", metadata: nil),
            ABSAudioTrack(index: 2, startOffset: 2, duration: 1, contentUrl: third.path, metadata: nil),
        ]
        let detail = LibraryItemDetail(
            id: "loadfail-playing-\(UUID().uuidString)",
            media: LibraryItemMedia(metadata: nil, duration: 3, chapters: nil, tracks: tracks),
            userMediaProgress: MediaProgress(currentTime: 1, duration: 3, progress: 1.0 / 3, isFinished: false, lastUpdate: nil))
        let model = PlayerViewModel(provider: MixedProvider(), stats: OwnStats.make())
        await model.load(item: detail)
        let queued = model.player?.items().count ?? 0
        #expect(queued == 2, "the precondition: the queue starts at the failed file, the third behind it")
        model.play()

        await waitFor { model.sourceHint?.kind == .loadFailed }
        #expect(model.sourceHint?.kind == .loadFailed, "the failure says so")
        #expect(!model.isPlaying, "playback stops at the failed file")
        #expect(abs(model.currentTime - 1) < 0.01, "the position is the start of the failed file: \(model.currentTime)")
        let left = model.player?.items().count ?? 0
        #expect(left == 0, "nothing behind the failed file is left to play: \(left)")

        model.play()
        let rebuilt = model.player?.items().count ?? 0
        #expect(rebuilt == 2, "the play builds the queue anew from the failed file: \(rebuilt)")
        model.player?.pause()
    }

    /// The third way: a track fails in the middle of playing it
    /// (`AVPlayerItemFailedToPlayToEndTime`), is built anew once, and fails
    /// again. The simulator does not make a file fail in the middle (a cut
    /// download fails at load there, measured), so the case sends the note
    /// the player hears, for the item that plays. The hold it leaves is the
    /// one of the other two ways: the position stays, nothing from the failed
    /// track on waits in the queue, and the next play builds anew at the held
    /// position instead of resuming the item that failed.
    @Test("a file fails in the middle of listening, after its one attempt again: stop at the spot, nothing stays in the queue, the next play rebuilds there", .needsAudio)
    func aTrackFailingMidwayTwiceHoldsLikeTheOthers() async throws {
        // Long, so the retry still plays when a busy machine looks at last.
        let first = try tone(seconds: 30)
        let second = try tone(seconds: 2)
        defer { for url in [first, second] { try? FileManager.default.removeItem(at: url) } }
        // It plays: its seconds count into statistics of its own.
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { true },
                                    stats: OwnStats.make())
        await model.load(item: detail([(first.path, 30), (second.path, 2)]))
        model.play()
        await waitFor { model.currentTime >= 1 }
        let failing = try #require(model.player?.currentItem, "the precondition: the first track plays")

        NotificationCenter.default.post(name: .AVPlayerItemFailedToPlayToEndTime, object: failing)
        await waitFor { model.player?.currentItem !== failing }
        let retried = try #require(model.player?.currentItem, "the one retry built a queue")
        #expect(retried !== failing, "the first failure builds the track anew once")
        #expect(model.isPlaying && model.sourceHint == nil, "the retry plays on without a hint")

        NotificationCenter.default.post(name: .AVPlayerItemFailedToPlayToEndTime, object: retried)
        await waitFor { model.sourceHint?.kind == .trackFailed }
        let held = model.currentTime
        #expect(model.sourceHint?.kind == .trackFailed, "the second failure says so")
        #expect(!model.isPlaying, "the second failure stops playback")
        #expect(held >= 1 && held < 30, "the position stays in the failed track: \(held)")
        let left = model.player?.items().count ?? 0
        #expect(left == 0, "nothing from the failed track on is left to play: \(left)")

        model.play()
        let rebuilt = try #require(model.player?.currentItem, "the play left a queue")
        #expect(rebuilt !== retried, "the play builds the track anew instead of resuming the failed item")
        #expect(model.player?.items().count == 2, "the rebuilt queue holds the failed track and the one behind it")
        #expect(abs(model.currentTime - held) < 0.01, "the rebuild keeps the held position: \(model.currentTime) for \(held)")
        model.stop()
    }

    /// The same third way for a station: the note comes from the one
    /// observer for every item, a station included, and its hold takes the
    /// station out of the queue as well. The next play builds it anew, one
    /// item, instead of resuming the stream that failed.
    @Test("a station fails in the middle of the stream, after its one attempt again: stop with a hint, the next play rebuilds it", .needsAudio)
    func aStationFailingMidwayTwiceIsBuiltAnew() async throws {
        let stream = try tone(seconds: 30)
        defer { try? FileManager.default.removeItem(at: stream) }
        let station = LibraryItemDetail(
            id: "radio:\(UUID().uuidString)",
            media: LibraryItemMedia(metadata: nil, duration: 30, chapters: nil, tracks: [
                ABSAudioTrack(index: 0, startOffset: 0, duration: 30, contentUrl: stream.path, metadata: nil),
            ]),
            userMediaProgress: nil)
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: station)
        model.play()
        await waitFor { model.currentTime >= 0.5 }
        let failing = try #require(model.player?.currentItem, "the precondition: the station plays")

        NotificationCenter.default.post(name: .AVPlayerItemFailedToPlayToEndTime, object: failing)
        await waitFor { model.player?.currentItem !== failing }
        let retried = try #require(model.player?.currentItem, "the one retry built the station anew")
        #expect(retried !== failing && model.isPlaying, "the first failure builds the station anew once and plays on")

        NotificationCenter.default.post(name: .AVPlayerItemFailedToPlayToEndTime, object: retried)
        await waitFor { model.sourceHint?.kind == .trackFailed }
        #expect(model.sourceHint?.kind == .trackFailed, "the second failure says so")
        #expect(!model.isPlaying, "the second failure stops the station")
        #expect((model.player?.items().count ?? 0) == 0, "the failed stream does not wait in the queue")

        model.play()
        let rebuilt = try #require(model.player?.currentItem, "the play left a queue")
        #expect(rebuilt !== retried, "the play builds the station anew instead of resuming the failed stream")
        #expect(model.player?.items().count == 1, "one item: the station")
        model.stop()
    }

    /// The same unreadable file, once with the network and once without: the
    /// hint carries the file's own cause, and without network the network,
    /// whose symbol says where to look.
    @Test("a load failure without network shows the network as the cause, with network the cause of the file", .needsAudio)
    func aLoadFailureWithoutNetworkShowsTheNetwork() async throws {
        let broken = try brokenFile()
        defer { try? FileManager.default.removeItem(at: broken) }
        var hints: [Bool: PlaybackNotice] = [:]
        for online in [true, false] {
            let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { online }, stats: OwnStats.make())
            await model.load(item: detail([(broken.path, 5)]))
            model.play()
            await waitFor { model.sourceHint?.kind == .loadFailed }
            hints[online] = model.sourceHint
            #expect(!model.isPlaying, "online \(online): the failure stops playback")
            model.stop()
        }
        let withNetwork = try #require(hints[true], "the precondition: the file fails to load")
        #expect(withNetwork != .loadFailed(.network), "the file's own cause is the network: \(withNetwork)")
        #expect(hints[false] == .loadFailed(.network), "without network: \(String(describing: hints[false]))")
    }

    /// A station whose stream cannot be loaded says that the station could
    /// not be reached, not the sentence of a file.
    @Test("a station whose stream does not load gets the sentence of the stream", .needsAudio)
    func aStationThatCannotLoadSaysTheStream() async throws {
        let broken = try brokenFile()
        defer { try? FileManager.default.removeItem(at: broken) }
        let station = LibraryItemDetail(
            id: "radio:\(UUID().uuidString)",
            media: LibraryItemMedia(metadata: nil, duration: 5, chapters: nil, tracks: [
                ABSAudioTrack(index: 0, startOffset: 0, duration: 5, contentUrl: broken.path, metadata: nil),
            ]),
            userMediaProgress: nil)
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: station)
        model.play()
        await waitFor { model.sourceHint != nil }
        #expect(model.sourceHint == .streamFailed, "the station says \(String(describing: model.sourceHint))")
        #expect(!model.isPlaying, "the failure stops the station")
        model.stop()
    }

    /// Bytes no decoder reads, under an audio name.
    private func brokenFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loadfail-\(UUID().uuidString).mp3")
        try Data((0..<20_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }).write(to: url)
        return url
    }

    private func detail(_ tracks: [(path: String, seconds: Double)]) -> LibraryItemDetail {
        var start = 0.0
        var built: [ABSAudioTrack] = []
        for (index, track) in tracks.enumerated() {
            built.append(ABSAudioTrack(index: index, startOffset: start, duration: track.seconds,
                                       contentUrl: track.path, metadata: nil))
            start += track.seconds
        }
        return LibraryItemDetail(
            id: "loadfail-local-\(UUID().uuidString)",
            media: LibraryItemMedia(metadata: nil, duration: start, chapters: nil, tracks: built),
            userMediaProgress: MediaProgress(currentTime: 0, duration: start, progress: 0, isFinished: false, lastUpdate: nil))
    }

    /// A downloaded file that is missing or broken fails to load and never
    /// fires FailedToPlayToEndTime. With network the track plays on from the
    /// server, the file goes and the hint says the download could not be
    /// read; without network it stops with that hint, not a network one, and
    /// the file stays.
    @Test("a missing or broken local file: with network on from the server, without network a stop, both times the hint about the download", .needsAudio)
    func aBrokenLocalFilePlaysOnFromTheServer() async throws {
        let server = try tone(seconds: 30)
        defer { try? FileManager.default.removeItem(at: server) }
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("loadfail-missing-\(UUID().uuidString).caf")
        for local in [missing, try brokenFile()] {
            let online = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [0: local] }, isOnline: { true }, stats: OwnStats.make())
            await online.load(item: detail([(server.path, 30)]))
            online.play()
            var seen: PlayerViewModel.SourceHint?
            await waitFor {
                seen = seen ?? online.sourceHint
                return online.currentTime > 0.5 || online.sourceHint?.kind == .loadFailed
            }
            #expect(seen == .downloadUnreadable, "\(local.pathExtension): the hint names the download: \(String(describing: seen))")
            #expect(online.isPlaying && online.currentTime > 0.5, "\(local.pathExtension): playback goes on: \(online.currentTime)")
            #expect(!FileManager.default.fileExists(atPath: local.path), "\(local.pathExtension): the failed file is dropped")
            online.stop()
        }
        let broken = try brokenFile()
        defer { try? FileManager.default.removeItem(at: broken) }
        let offline = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [0: broken] }, isOnline: { false }, stats: OwnStats.make())
        await offline.load(item: detail([(server.path, 30)]))
        offline.play()
        await waitFor { offline.sourceHint != nil }
        #expect(offline.sourceHint == .downloadUnreadableOffline,
                "offline the hint names the download, not the network: \(String(describing: offline.sourceHint))")
        #expect(!offline.isPlaying, "offline playback stops")
        #expect(FileManager.default.fileExists(atPath: broken.path), "offline the file stays")
        offline.stop()
    }

    /// A later track that fails only after the track before has ended: the
    /// queue has moved past it by then, and its failure comes too late to
    /// hold ahead. The gap in the playing index holds it all the same.
    /// Under load the queue can run on into the file behind before the word
    /// is taken; playback then comes back, so the case asks where it ends up
    /// and not how far it was. `aPassedFileHoldsAtItsStart` forces that order.
    @Test("a later file that fails only after the end of the file before it stops at its start, and nothing behind it goes on", .needsAudio)
    func aLateFailureHoldsAtItsStart() async throws {
        let first = try tone(seconds: 1)
        let third = try tone(seconds: 3)
        defer {
            for url in [first, third] { try? FileManager.default.removeItem(at: url) }
        }
        let host = try await SlowFailHost.start(delay: 2)
        defer { host.stop() }
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: detail([(first.path, 1), ("http://127.0.0.1:\(host.port)/slow.mp3", 1), (third.path, 3)]))
        let started = Date()
        model.play()
        await waitFor({ model.sourceHint?.kind == .loadFailed }, seconds: 20)
        #expect(Date().timeIntervalSince(started) > 1.5,
                "the precondition: the failure came after the track before had ended")
        #expect(model.sourceHint?.kind == .loadFailed, "the late failure says so: \(String(describing: model.sourceHint))")
        #expect(!model.isPlaying, "playback stops at the failed track")
        #expect(abs(model.currentTime - 1) < 0.01, "the position is the start of the failed track: \(model.currentTime)")
        // Nothing can move the held position any more: no item from the
        // failed track on waits in the queue and the player runs at no rate.
        // The track before may still stand there at its end.
        #expect(model._testQueuedTracks().allSatisfy { $0 < 1 }, "the track behind the failed one still waits to play: \(model._testQueuedTracks())")
        #expect(model.player?.rate == 0, "the player still runs")
        model.stop()
    }

    // MARK: The word comes after the queue has moved on

    /// The words of failed items, held until the case lets them go.
    @MainActor
    final class HeldWords {
        private var words: [@MainActor () -> Void] = []
        var isEmpty: Bool { words.isEmpty }
        func hold(on model: PlayerViewModel) {
            model.takingLoadFailure = { [weak self] word in self?.words.append(word) }
        }
        func release() {
            let held = words
            words = []
            for word in held { word() }
        }
    }

    /// Plays until the queue has run past file 1, whose word is held, and
    /// stands in file 2. The queue skips a file that failed when the one
    /// before it ends, so this order comes every time.
    private func playPastTheFailedFile(_ model: PlayerViewModel, _ words: HeldWords) async throws {
        model.play()
        await waitFor({ !words.isEmpty && model.placeTrackIndex == 2 }, seconds: 20)
        try #require(!words.isEmpty && model.placeTrackIndex == 2 && model.isPlaying,
                     "the precondition: file 1 failed, and the queue plays file 2")
    }

    /// The last file has played to its end and left the queue. The case says
    /// so: the player's own word comes outside the case's task, and the end
    /// would be kept in the app's settings and the app's widget.
    private func playsToItsEnd(_ model: PlayerViewModel) async throws {
        let last = try #require(model.player?.items().last, "the precondition: the last file is in the queue")
        model.player?.removeAllItems()
        NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: last)
        await waitFor { model.isFinished && !model.isPlaying }
        try #require(model.isFinished && !model.isPlaying, "the precondition: the book ended")
    }

    @Test("a file that failed is passed before its word is taken: playback comes back to its start and holds there with a hint, playing or paused",
          .needsAudio, arguments: [false, true])
    func aPassedFileHoldsAtItsStart(paused: Bool) async throws {
        let first = try tone(seconds: 1), third = try tone(seconds: 30)
        defer { for url in [first, third] { try? FileManager.default.removeItem(at: url) } }
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.answerInOwnSettings()
        let words = HeldWords()
        words.hold(on: model)
        let title = detail([(first.path, 1), ("dead.mp3", 1), (third.path, 30)])
        await model.load(item: title)
        defer { model.stop() }
        try await playPastTheFailedFile(model, words)
        if paused {
            model.pause()
            let round = try #require(model.pauseRound, "the pause keeps no round")
            await round.value
        }
        let moment = try #require(ListeningStore.positions()[title.id]?[1], "the precondition: a stand is kept before playback goes back")
        words.release()

        #expect(model.sourceHint?.kind == .loadFailed, "nothing says that a file was left out: \(String(describing: model.sourceHint))")
        #expect(!model.isPlaying && model.player?.rate == 0, "the book plays on behind the file it left out")
        #expect(abs(model.currentTime - 1) < 0.01, "the position is not the start of the failed file: \(model.currentTime)")
        #expect(model._testQueuedTracks().isEmpty, "a file still waits to play: \(model._testQueuedTracks())")
        let kept = try #require(ListeningStore.position(title.id), "the device keeps no stand")
        #expect(abs(kept - 1) < 0.01, "the kept stand is behind the file nobody heard: \(kept)")
        #expect((ListeningStore.positions()[title.id]?[1] ?? 0) > moment,
                "the corrected stand is no younger than the one it replaces, a write on its way would take it off")

        model.play()
        #expect(model._testQueuedTracks() == [1, 2], "the next play does not begin at the failed file: \(model._testQueuedTracks())")
    }

    @Test("the file playback was to begin in fails and is passed: playback holds at the place it was to begin at", .needsAudio)
    func aPassedFirstFileHoldsAtItsPlace() async throws {
        let second = try tone(seconds: 30)
        defer { try? FileManager.default.removeItem(at: second) }
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        let tracks = detail([("dead.mp3", 600), (second.path, 30)])
        await model.load(item: LibraryItemDetail(
            id: tracks.id, media: tracks.media,
            userMediaProgress: MediaProgress(currentTime: 300, duration: 630, progress: 0.5, isFinished: false, lastUpdate: nil)))
        defer { model.stop() }
        try #require(model.currentTime == 300, "the precondition: the book begins inside its first file")
        model.play()
        await waitFor { !words.isEmpty }
        // A queue that still stands at the failed file is moved on.
        if model._testQueuedTracks().first == 0 { model.player?.advanceToNextItem() }
        await eventually("the clock finds the queue in file 1", within: .seconds(15)) {
            await model.clockCalled(at: .zero).value
            return model.placeTrackIndex == 1
        }
        try #require(!words.isEmpty && model.placeTrackIndex == 1, "the precondition: the queue plays file 1")
        words.release()
        #expect(model.sourceHint?.kind == .loadFailed, "nothing says it: \(String(describing: model.sourceHint))")
        #expect(!model.isPlaying, "the book plays on behind the file it left out")
        #expect(abs(model.currentTime - 300) < 0.01, "the place is lost: \(model.currentTime)")
    }

    @Test("the file behind ends just as playback went back to the first file of the queue: the place it was to begin at stays", .needsAudio)
    func anEndBehindKeepsThePlaceGoneBackTo() async throws {
        let second = try tone(seconds: 30)
        defer { try? FileManager.default.removeItem(at: second) }
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        let tracks = detail([("dead.mp3", 600), (second.path, 30)])
        await model.load(item: LibraryItemDetail(
            id: tracks.id, media: tracks.media,
            userMediaProgress: MediaProgress(currentTime: 300, duration: 630, progress: 0.5, isFinished: false, lastUpdate: nil)))
        defer { model.stop() }
        let queued = model.player?.items() ?? []
        try #require(queued.count == 2 && model.currentTime == 300, "the precondition: the book begins inside its first file")
        model.play()
        await waitFor { !words.isEmpty }
        // A queue that still stands at the failed file is moved on.
        if model._testQueuedTracks().first == 0 { model.player?.advanceToNextItem() }
        await eventually("the clock finds the queue in file 1", within: .seconds(15)) {
            await model.clockCalled(at: .zero).value
            return model.placeTrackIndex == 1
        }
        try #require(!words.isEmpty && model.placeTrackIndex == 1, "the precondition: the queue plays file 1")
        words.release()
        try #require(model.placeTrackIndex == 0 && abs(model.currentTime - 300) < 0.01, "the precondition: playback went back to file 0")
        NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: queued[1])
        await waitFor { model._testEndedTrack == 1 }
        try #require(model._testEndedTrack == 1, "the precondition: the end of file 1 was told")
        #expect(abs(model.currentTime - 300) < 0.01, "the end of the file behind moved the place to \(model.currentTime) s")
        #expect(!model.isPlaying && model.sourceHint?.kind == .loadFailed, "\(String(describing: model.sourceHint))")
    }

    @Test("the next file fails, and its word comes only when the file before has left the queue: the book holds at its start with a sentence",
          .needsAudio)
    func aFailureOverAnEmptyQueueHolds() async throws {
        let first = try tone(seconds: 30)
        defer { try? FileManager.default.removeItem(at: first) }
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        await model.load(item: detail([(first.path, 30), ("dead.mp3", 1)]))
        defer { model.stop() }
        let heard = try #require(model.player?.currentItem, "the precondition: the first file is in the queue")
        model.play()
        await waitFor { !words.isEmpty && model.currentTime > 0 }
        // A file leaves the queue once it has played to its end. An empty
        // queue without that end is one whose files all failed: no hold.
        NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: heard)
        await waitFor { model._testEndedTrack == 0 }
        try #require(model._testEndedTrack == 0, "the precondition: the end of the first file was told")
        model.player?.removeAllItems()
        try #require(!words.isEmpty && model.isPlaying && model.placeTrackIndex == 0,
                     "the precondition: the word is held, and the book plays its first file")
        words.release()
        #expect(model.sourceHint?.kind == .loadFailed, "nothing says it: \(String(describing: model.sourceHint))")
        #expect(!model.isPlaying, "the book says it plays while its queue is empty")
        #expect(abs(model.currentTime - 30) < 0.01, "it does not hold at the start of the failed file: \(model.currentTime)")
    }

    @Test("a passed file whose download cannot be read plays from the server, from its start", .needsAudio)
    func aPassedBrokenDownloadPlaysFromTheServer() async throws {
        let first = try tone(seconds: 1), server = try tone(seconds: 30), third = try tone(seconds: 30)
        let broken = try brokenFile()
        defer { for url in [first, server, third, broken] { try? FileManager.default.removeItem(at: url) } }
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [1: broken] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        await model.load(item: detail([(first.path, 1), (server.path, 30), (third.path, 30)]))
        defer { model.stop() }
        try await playPastTheFailedFile(model, words)
        words.release()
        #expect(model.sourceHint == .downloadUnreadable, "the hint names the download: \(String(describing: model.sourceHint))")
        #expect(model.isPlaying && model._testQueuedTracks() == [1, 2], "file 1 does not play: \(model._testQueuedTracks())")
        #expect(model.currentTime >= 1 && model.currentTime < 10, "it does not begin at the start of file 1: \(model.currentTime)")
        #expect(!FileManager.default.fileExists(atPath: broken.path), "the failed file is dropped")
    }

    /// Files, and one address that a case moves: file 1 lies where `second`
    /// says. With a sign-in every stream is planned and can ask for a renewed one.
    final class MovingSource: AudioProvider {
        var second = URL(string: DeadTrack.address())!
        var streamAuthHeaders: [String: String] = [:]
        /// What the source does when it is asked whether its access holds.
        var confirm: () -> Void = {}
        private(set) var written: [Double] = []
        /// Writes wait on their way until a case lets them go.
        var holdsWrites = false
        var providerId: String { "moving" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities = []
        /// The detail the source answers with; nil answers 404.
        var answer: LibraryItemDetail?
        func confirmAccess() async { confirm() }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            guard let answer else { throw NSError(domain: "moving", code: 404) }
            return answer
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? {
            switch contentPath {
            case "second": second
            case "nowhere": nil
            default: URL(fileURLWithPath: contentPath)
            }
        }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            if holdsWrites { await eventually("the case lets the write go", within: .seconds(60)) { !holdsWrites } }
            written.append(currentTime)
        }
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// The word is taken in time here, and www is asked about it; the answer
    /// is what comes after the queue has moved on.
    @Test("the queue passes a failed file of Gutenberg while www is asked: www down plays that file from the mirror, www up holds at its start",
          .needsAudio, arguments: [true, false])
    func aFilePassedWhileGutenbergIsAsked(down: Bool) async throws {
        let first = try tone(seconds: 1), mirrored = try tone(seconds: 30), third = try tone(seconds: 30)
        defer { for url in [first, mirrored, third] { try? FileManager.default.removeItem(at: url) } }
        let source = MovingSource()
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.asksGutenberg = { [weak model] _ in
            await eventually("the queue plays file 2 before www answers", within: .seconds(20)) { model?.placeTrackIndex == 2 }
            source.second = mirrored
            return down
        }
        let words = HeldWords()
        words.hold(on: model)
        await model.load(item: detail([(first.path, 1), ("second", 30), (third.path, 30)]))
        defer { model.stop() }
        // Taken before it fails: the queue may drop a failed item.
        let queued = model.player?.items() ?? []
        try #require(queued.count == 3, "the precondition: all three files are queued")
        await waitFor { !words.isEmpty }
        // The dead address stands for www from here on.
        source.second = URL(string: "https://www.gutenberg.org/files/9272/mp3/9272-000.mp3")!
        model.play()
        model._testLoadFailed(queued[1])
        let asked = try #require(model.mirrorRound, "nobody asks www")
        await asked.value
        #expect(model.currentTime >= 1 && model.currentTime < 10, "file 1 is left out: \(model.currentTime)")
        #expect(model.isPlaying == down)
        #expect(model._testQueuedTracks() == (down ? [1, 2] : []), "\(model._testQueuedTracks())")
        #expect((model.sourceHint?.kind == .loadFailed) == !down, "\(String(describing: model.sourceHint))")
    }

    @Test("an expired access: the file the queue ran past plays with the renewed one, without a hint; an access that did not change holds at its start",
          .needsAudio, arguments: [true, false])
    func aPassedFileAsksForARenewedAccess(renews: Bool) async throws {
        let first = try tone(seconds: 1), good = try tone(seconds: 30), third = try tone(seconds: 30)
        defer { for url in [first, good, third] { try? FileManager.default.removeItem(at: url) } }
        // The end of the stream can be asked, and what it sends is no sound.
        let host = try HeaderRedirectMeasureTests.RecordingHost(body: Data(repeating: 7, count: 20_000), contentType: "audio/mpeg")
        try await host.start()
        defer { host.stop() }
        let source = MovingSource()
        source.second = try #require(URL(string: "http://127.0.0.1:\(host.port)/part.mp3"))
        source.streamAuthHeaders = ["Authorization": "Bearer one"]
        source.confirm = { [weak source] in
            guard renews else { return }
            source?.streamAuthHeaders = ["Authorization": "Bearer two"]
            source?.second = good
        }
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        await model.load(item: detail([(first.path, 1), ("second", 30), (third.path, 30)]))
        defer { model.stop() }
        await model._testPlansSettled()
        try #require(model._testQueuedTracks() == [0, 1, 2], "the precondition: file 1 was planned and joined")
        try await playPastTheFailedFile(model, words)
        words.release()
        #expect(model.placeTrackIndex == 1 && !model._testQueuedTracks().contains(2), "file 2 plays on while the source is asked")
        await waitFor { renews ? model._testQueuedTracks() == [1, 2] : !model.isPlaying }
        #expect(model.isPlaying == renews && model.currentTime >= 1 && model.currentTime < 10, "stands at \(model.currentTime)")
        #expect((model.sourceHint?.kind == .loadFailed) == !renews, "\(String(describing: model.sourceHint))")
        #expect(!model.waitsOnTheStream || renews, "the wait still shows on a book that holds")
    }

    @Test("the book ends behind the failed file before its word is taken: it is not finished, and holds at the start of that file", .needsAudio)
    func aBookThatEndedPastTheFailedFileIsNotFinished() async throws {
        let first = try tone(seconds: 1), third = try tone(seconds: 30)
        defer { for url in [first, third] { try? FileManager.default.removeItem(at: url) } }
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        let title = detail([(first.path, 1), ("dead.mp3", 1), (third.path, 30)])
        await model.load(item: title)
        defer { model.stop() }
        try await playPastTheFailedFile(model, words)
        try await playsToItsEnd(model)
        await waitFor { (ListeningStore.position(title.id) ?? 0) > 30 }
        try #require((ListeningStore.position(title.id) ?? 0) > 30, "the precondition: the end of the book is kept")
        words.release()
        #expect(!model.isFinished, "the book counts as finished though a file was left out")
        #expect(abs(model.currentTime - 1) < 0.01, "stands at \(model.currentTime)")
        #expect(model.sourceHint?.kind == .loadFailed, "\(String(describing: model.sourceHint))")
        await waitFor { (ListeningStore.position(title.id) ?? 8) < 2 }
        #expect((ListeningStore.position(title.id) ?? 8) < 2, "the kept stand is the end of the book")
    }

    @Test("the word comes while the write of the book's end is on its way: nothing follows the book", .needsAudio)
    func aBookThatDidNotEndStartsNothingAfterIt() async throws {
        let first = try tone(seconds: 1), third = try tone(seconds: 30)
        defer { for url in [first, third] { try? FileManager.default.removeItem(at: url) } }
        let source = MovingSource()
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        var ended: [String] = []
        model.onBookFinished = { ended.append($0) }
        let words = HeldWords()
        words.hold(on: model)
        await model.load(item: detail([(first.path, 1), ("second", 1), (third.path, 30)]))
        defer { model.stop() }
        try await playPastTheFailedFile(model, words)
        source.holdsWrites = true
        try await playsToItsEnd(model)
        try #require((WidgetSnapshot.load()?.fraction ?? 0) > 0.9, "the precondition: the widget shows the end of the book")
        let before = source.written.count
        words.release()
        source.holdsWrites = false
        // The write of the end lands first, the corrected place after it.
        await waitFor { source.written.count > before && (source.written.last ?? 8) < 2 }
        try #require(source.written.count > before && (source.written.last ?? 8) < 2, "the precondition: both writes landed")
        await waitFor { !model.syncInFlight }
        for _ in 0..<20 { await Task { @MainActor in }.value }
        #expect(ended.isEmpty, "the next title starts though a file was left out")
        #expect(!model.isFinished && abs(model.currentTime - 1) < 0.01, "stands at \(model.currentTime)")
        #expect((WidgetSnapshot.load()?.fraction ?? 1) < 0.5, "the widget shows the book at its end")
    }

    @Test("a jump has landed and its write is on its way: a file the queue passes meanwhile is not left out", .needsAudio)
    func aFilePassedDuringTheWriteOfAJump() async throws {
        let first = try tone(seconds: 10), third = try tone(seconds: 30)
        defer { for url in [first, third] { try? FileManager.default.removeItem(at: url) } }
        let source = MovingSource()
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        await model.load(item: detail([(first.path, 10), ("second", 1), (third.path, 30)]))
        defer { model.stop() }
        model.play()
        await waitFor { model.currentTime > 0.5 }
        source.holdsWrites = true
        defer { source.holdsWrites = false }
        let jump = Task { await model.seek(to: 8) }
        try await playPastTheFailedFile(model, words)
        words.release()
        #expect(model.sourceHint?.kind == .loadFailed && !model.isPlaying, "\(String(describing: model.sourceHint))")
        #expect(abs(model.currentTime - 10) < 0.01, "stands at \(model.currentTime)")
        source.holdsWrites = false
        await jump.value
    }

    @Test("www of Gutenberg answers while the write of a landed jump is on its way: playback goes on where it is, not where the jump landed", .needsAudio)
    func aMirrorAnswerDuringTheWriteOfAJump() async throws {
        let first = try tone(seconds: 60), mirrored = try tone(seconds: 30)
        defer { for url in [first, mirrored] { try? FileManager.default.removeItem(at: url) } }
        let source = MovingSource()
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.asksGutenberg = { [weak model] _ in
            await eventually("playback has left the place of the jump", within: .seconds(20)) { (model?.currentTime ?? 0) >= 23 }
            source.second = mirrored
            return true
        }
        let words = HeldWords()
        words.hold(on: model)
        await model.load(item: detail([(first.path, 60), ("second", 30)]))
        defer { model.stop() }
        // Taken before it fails: the queue may drop a failed item.
        let queued = model.player?.items() ?? []
        try #require(queued.count == 2, "the precondition: both files are queued")
        await waitFor { !words.isEmpty }
        source.second = URL(string: "https://www.gutenberg.org/files/9272/mp3/9272-000.mp3")!
        model.play()
        model._testLoadFailed(queued[1])
        source.holdsWrites = true
        defer { source.holdsWrites = false }
        @MainActor final class Returned { var value = false }
        let returned = Returned()
        let jump = Task { @MainActor in await model.seek(to: 20); returned.value = true }
        let asked = try #require(model.mirrorRound, "nobody asks www")
        await asked.value
        #expect(!returned.value, "the precondition: the write of the jump is still on its way")
        #expect(model.currentTime >= 22.5, "back at the place of the jump: \(model.currentTime)")
        source.holdsWrites = false
        await jump.value
    }

    @Test("a jump on its way is refused in the end: the word that came meanwhile counts, the book holds at the file it left out", .needsAudio)
    func aRefusedJumpGivesTheWordBack() async throws {
        let first = try tone(seconds: 1), third = try tone(seconds: 60)
        defer { for url in [first, third] { try? FileManager.default.removeItem(at: url) } }
        // It sends every ask on, after a while, to a port where nobody listens.
        let host = try HeaderRedirectMeasureTests.RecordingHost(body: Data(), contentType: "audio/x-caf", delay: 3)
        host.redirecting.withLock { $0 = "/net" }
        host.redirect(to: try #require(URL(string: DeadTrack.address("gone.caf"))))
        try await host.start()
        defer { host.stop() }
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [
            (first.path, 1), ("/nowhere/\(UUID().uuidString).mp3", 1), (third.path, 60), ("net/far.caf", 60),
        ])
        source.port = host.port
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        await model.load(item: try await source.fetchItemDetail(itemId: "refused-\(UUID().uuidString)"))
        defer { model.stop() }
        try await playPastTheFailedFile(model, words)
        let jump = try await underWay(model) { await model.seek(to: 72) }
        words.release()
        try #require(model.isPlaying && model.sourceHint == nil, "the precondition: the word waits for the jump")
        await jump.value
        #expect(model.sourceHint?.kind == .loadFailed && !model.isPlaying, "the word is lost: \(String(describing: model.sourceHint))")
        #expect(abs(model.currentTime - 1) < 0.01, "stands at \(model.currentTime)")
    }

    // What stays: these play on.

    @Test("a file that played and fails afterwards stops nothing", .needsAudio)
    func aHeardFileThatFailsAfterwardsStopsNothing() async throws {
        let first = try tone(seconds: 3), second = try tone(seconds: 30)
        defer { for url in [first, second] { try? FileManager.default.removeItem(at: url) } }
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: detail([(first.path, 3), (second.path, 30)]))
        defer { model.stop() }
        let heard = try #require(model.player?.currentItem)
        model.play()
        await waitFor { model.currentTime >= 1 }
        try #require(model.placeTrackIndex == 0, "the precondition: the first file is heard")
        await waitFor { model.placeTrackIndex == 1 }
        let playing = try #require(model.player?.currentItem, "the precondition: the second file plays")
        model._testLoadFailed(heard)
        #expect(model.isPlaying && model.sourceHint == nil, "a file already heard stopped the book: \(String(describing: model.sourceHint))")
        #expect(model.player?.currentItem === playing && model.currentTime >= 3, "the place moved to \(model.currentTime)")
    }

    @Test("a jump over the failed file replaced its queue: the word that comes afterwards stops nothing", .needsAudio)
    func aJumpOverTheFailedFileStands() async throws {
        let first = try tone(seconds: 30), third = try tone(seconds: 30)
        defer { for url in [first, third] { try? FileManager.default.removeItem(at: url) } }
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        await model.load(item: detail([(first.path, 30), ("dead.mp3", 10), (third.path, 30)]))
        defer { model.stop() }
        model.play()
        await waitFor { !words.isEmpty }
        await model.seek(to: 45)
        let playing = try #require(model.player?.currentItem, "the precondition: the jump built a queue")
        words.release()
        #expect(model.isPlaying && model.sourceHint == nil, "the jump was taken back: \(String(describing: model.sourceHint))")
        #expect(model.player?.currentItem === playing && model.currentTime >= 45, "the place moved to \(model.currentTime)")
    }

    @Test("the person jumps inside the file the queue ran on to: the word of the file left out does not take the jump back", .needsAudio)
    func aJumpBehindThePassedFileStands() async throws {
        let first = try tone(seconds: 1), third = try tone(seconds: 60)
        defer { for url in [first, third] { try? FileManager.default.removeItem(at: url) } }
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        await model.load(item: detail([(first.path, 1), ("dead.mp3", 1), (third.path, 60)]))
        defer { model.stop() }
        try await playPastTheFailedFile(model, words)
        await model.seek(to: 32)
        words.release()
        #expect(model.isPlaying && model.sourceHint == nil, "the jump was taken back: \(String(describing: model.sourceHint))")
        #expect(model.currentTime >= 32, "the place moved to \(model.currentTime)")
    }

    /// Runs the jump until it waits for the player or for its stream.
    private func underWay(_ model: PlayerViewModel, _ jump: @escaping @MainActor () async -> Void) async throws -> Task<Void, Never> {
        let task = Task { await jump() }
        for _ in 0..<1_000 where !model._testJumps { await Task.yield() }
        try #require(model._testJumps, "the precondition: the jump is on its way")
        return task
    }

    @Test("the word comes while a jump of the person is on its way, in the file behind or to another one: the jump stands and plays",
          .needsAudio, arguments: [false, true])
    func aJumpOnItsWayStands(toAnotherFile: Bool) async throws {
        let first = try tone(seconds: 1), third = try tone(seconds: 60), far = try tone(seconds: 60)
        defer { for url in [first, third, far] { try? FileManager.default.removeItem(at: url) } }
        // Its answers take a while, so the jump there waits for its plan.
        let host = try HeaderRedirectMeasureTests.RecordingHost(body: try Data(contentsOf: far), contentType: "audio/x-caf", delay: 3)
        try await host.start()
        defer { host.stop() }
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [
            (first.path, 1), ("/nowhere/\(UUID().uuidString).mp3", 1), (third.path, 60), ("net/far.caf", 60),
        ])
        source.port = host.port
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        await model.load(item: try await source.fetchItemDetail(itemId: "on-its-way-\(UUID().uuidString)"))
        defer { model.stop() }
        try await playPastTheFailedFile(model, words)
        let target = toAnotherFile ? 72.0 : 32.0
        let jump = try await underWay(model) { await model.seek(to: target) }
        words.release()
        await jump.value
        #expect(model.isPlaying && model.sourceHint?.kind != .loadFailed, "the jump ends in silence: \(String(describing: model.sourceHint))")
        #expect(model.currentTime >= target, "the place moved to \(model.currentTime)")
        #expect(model.placeTrackIndex == (toAnotherFile ? 3 : 2))
    }

    @Test("a move the person did not make is on its way when the word comes: the book holds at the failed file, the move does not take it away", .needsAudio)
    func aRewindOnItsWayGivesWay() async throws {
        let first = try tone(seconds: 1), third = try tone(seconds: 60)
        defer { for url in [first, third] { try? FileManager.default.removeItem(at: url) } }
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        await model.load(item: detail([(first.path, 1), ("dead.mp3", 1), (third.path, 60)]))
        defer { model.stop() }
        try await playPastTheFailedFile(model, words)
        let rewind = try await underWay(model) { await model.seek(to: 32, userInitiated: false, settles: false) }
        words.release()
        // Its item is gone: the move ends, or it never comes back.
        _ = await TaskWait.ends(rewind, within: 5)
        #expect(model.sourceHint?.kind == .loadFailed && !model.isPlaying, "\(String(describing: model.sourceHint))")
        #expect(abs(model.currentTime - 1) < 0.01, "the move took the place: \(model.currentTime)")
    }

    @Test("another device's place was taken over in the file behind: the late word does not go back over it", .needsAudio)
    func aPlaceTakenOverStands() async throws {
        let first = try tone(seconds: 1), third = try tone(seconds: 60)
        defer { for url in [first, third] { try? FileManager.default.removeItem(at: url) } }
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        await model.load(item: detail([(first.path, 1), ("dead.mp3", 1), (third.path, 60)]))
        defer { model.stop() }
        try await playPastTheFailedFile(model, words)
        await model.seek(to: 32, userInitiated: false)
        words.release()
        #expect(model.isPlaying && model.currentTime >= 32, "the place moved to \(model.currentTime)")
    }

    @Test("a newer stand of another device is stored while the book is paused: going back to the failed file writes nothing over it", .needsAudio)
    func aNewerStandIsNotOverwritten() async throws {
        let first = try tone(seconds: 1), third = try tone(seconds: 60)
        defer { for url in [first, third] { try? FileManager.default.removeItem(at: url) } }
        let source = MovingSource()
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        let title = detail([(first.path, 1), ("second", 1), (third.path, 60)])
        await model.load(item: title)
        defer { model.stop() }
        try await playPastTheFailedFile(model, words)
        model.pause()
        let round = try #require(model.pauseRound, "the pause keeps no round")
        await round.value
        ListeningStore.record(title.id, position: 50, duration: 62, atMs: Date().timeIntervalSince1970 * 1000 + 60_000)
        let before = source.written.count
        words.release()
        try #require(model.sourceHint?.kind == .loadFailed, "the precondition: the word was taken")
        // A write would follow in a task of its own.
        for _ in 0..<20 { await Task { @MainActor in }.value }
        #expect(ListeningStore.position(title.id) == 50, "the stand is \(ListeningStore.position(title.id) ?? -1)")
        #expect(source.written.count == before, "written: \(source.written)")
    }

    @Test("the word comes after the title was left: it drops no download and moves no stand", .needsAudio)
    func aStoppedModelTakesNoWord() async throws {
        let first = try tone(seconds: 1), server = try tone(seconds: 30), third = try tone(seconds: 30)
        let broken = try brokenFile()
        defer { for url in [first, server, third, broken] { try? FileManager.default.removeItem(at: url) } }
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [1: broken] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        await model.load(item: detail([(first.path, 1), (server.path, 30), (third.path, 30)]))
        try await playPastTheFailedFile(model, words)
        model.stop()
        let left = model.currentTime
        words.release()
        #expect(model.currentTime == left, "the place of a title that was left moved to \(model.currentTime)")
        #expect(FileManager.default.fileExists(atPath: broken.path), "a title that was left dropped its download")
        #expect(model.sourceHint == nil)
    }

    @Test("a jump while a dropped download waits for its stream goes where it was sent, and the stream that comes later does not take it back", .needsAudio)
    func aJumpDuringTheRebuildStands() async throws {
        let far = try tone(seconds: 60), broken = try brokenFile()
        defer { for url in [far, broken] { try? FileManager.default.removeItem(at: url) } }
        let host = try HeaderRedirectMeasureTests.RecordingHost(body: try Data(contentsOf: far), contentType: "audio/x-caf", delay: 2)
        try await host.start()
        defer { host.stop() }
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [("net/one.caf", 60), (far.path, 60), (far.path, 60)])
        source.port = host.port
        let model = PlayerViewModel(provider: source, localTracks: { _ in [0: broken] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await source.fetchItemDetail(itemId: "rebuild-\(UUID().uuidString)"))
        defer { model.stop() }
        model.play()
        await waitFor { !host.recorded.isEmpty }
        try #require(!host.recorded.isEmpty, "the precondition: the stream of the dropped download is asked")
        await model.seek(to: 130)
        try #require(model.placeTrackIndex == 2, "the precondition: the jump built a queue")
        await model._testPlansSettled()
        for _ in 0..<20 { await Task { @MainActor in }.value }
        #expect(model.placeTrackIndex == 2, "the stream took the jump back")
        #expect(model.isPlaying && model.currentTime >= 130, "stands at \(model.currentTime)")
    }

    @Test("music: a song that failed and was passed stays passed, the next one plays on", .needsAudio)
    func aPassedSongStaysPassed() async throws {
        let first = try tone(seconds: 1), third = try tone(seconds: 30)
        defer { for url in [first, third] { try? FileManager.default.removeItem(at: url) } }
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.listenHistory = ListenHistory(database: OwnDatabase.make(), identity: { nil })
        let words = HeldWords()
        words.hold(on: model)
        let songs = detail([(first.path, 1), ("dead.mp3", 1), (third.path, 30)])
        await model.load(item: LibraryItemDetail(id: FreeCatalog.jamendoPrefix + UUID().uuidString, media: songs.media,
                                                 userMediaProgress: nil))
        defer { model.stop() }
        try #require(model.isMusicItem, "the precondition: the title is music")
        try await playPastTheFailedFile(model, words)
        let playing = model.player?.currentItem
        words.release()
        #expect(model.isPlaying && model.sourceHint == .songSkipped, "the album stopped, or nothing says that a song is missing: \(String(describing: model.sourceHint))")
        #expect(model.player?.currentItem === playing && model.currentTime >= 2, "the place moved to \(model.currentTime)")
    }

    // MARK: A load that built nothing

    @Test("a title of one file whose stream could not be asked: the next start loads it again and plays, and says so again while nobody answers",
          .needsAudio, arguments: [true, false])
    func aStartAfterALoadThatBuiltNothing(byATapOnTheTitle: Bool) async throws {
        let file = try tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let host = try HeaderRedirectMeasureTests.RecordingHost(body: try Data(contentsOf: file), contentType: "audio/x-caf")
        try await host.start()
        defer { host.stop() }
        // Nobody listens at its first port.
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [("net/one.caf", 60)])
        let coordinator = CoordinatorRig.make(provider: source)
        coordinator.route = { _ in source }
        defer { coordinator.viewModel?.stop() }
        let title = LibraryItem(id: "unbuilt-\(UUID().uuidString)",
                                media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil), addedAt: nil)
        try await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: title)
            let model = try #require(coordinator.viewModel, "the precondition: the title stands in the player")
            try #require(model.player == nil && model.sourceHint?.kind == .cannotPlay, "the precondition: the load built nothing and said so")
            @MainActor func again() async {
                if byATapOnTheTitle { await coordinator.open(item: title) } else { model.togglePlayPause() }
            }

            model.sourceHint = nil
            await again()
            await waitFor { model.sourceHint != nil }
            #expect(model.sourceHint?.kind == .cannotPlay, "the second start says nothing")
            #expect(!model.isPlaying && model.player == nil)

            source.port = host.port
            await again()
            await waitFor { model.isPlaying }
            #expect(model.isPlaying && model.player?.currentItem != nil, "the server answers, and the start still plays nothing")
            #expect(coordinator.viewModel === model, "the title was opened a second time")
        }
    }

    @Test("an open whose stream cannot be asked asks once and says so: the title, a place in it, a chapter of Up Next, which stays there",
          arguments: ["title", "place", "chapter"])
    func anOpenThatBuildsNothingAsksOnce(what: String) async throws {
        let host = try HeaderRedirectMeasureTests.RecordingHost(body: Data(), contentType: "audio/x-caf")
        // Every ask is sent on to a port where nobody listens.
        host.redirecting.withLock { $0 = "/net" }
        host.redirect(to: try #require(URL(string: DeadTrack.address("gone.caf"))))
        try await host.start()
        defer { host.stop() }
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [("net/one.caf", 60)], chapters: [
            ABSChapter(id: 0, start: 0, end: 30, title: "One"), ABSChapter(id: 1, start: 30, end: 60, title: "Two"),
        ])
        source.port = host.port
        let coordinator = CoordinatorRig.make(provider: source)
        coordinator.route = { _ in source }
        defer { coordinator.viewModel?.stop() }
        func item(_ id: String) -> LibraryItem {
            LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil), addedAt: nil)
        }
        let id = "li_unbuilt-\(UUID().uuidString)"
        let entry = ItemNamespace.chapterEntryId(bookId: id, startMs: 30_000)
        coordinator.resolveBook = { item($0) }
        coordinator.orders.playLast(entry)
        await Reachability.$assumed.withValue(true) {
            switch what {
            case "place": await coordinator.open(item: item(id), thenSeekTo: 30)
            case "chapter": await coordinator.open(item: item(entry))
            default: await coordinator.open(item: item(id))
            }
        }
        #expect(coordinator.orders.contains(entry) && coordinator.orders.running == nil, "the chapter left Up Next unheard")
        #expect(coordinator.viewModel?.sourceHint?.kind == .cannotPlay, "the open says nothing")
        #expect(host.recorded.count == 1, "the open asked \(host.recorded.count) times")
    }

    @Test("a chapter tapped again after its book could not be loaded: the book is loaded again, says so when it fails, and plays from the chapter when it answers", .needsAudio)
    func aChapterTappedAgainLoadsItsBook() async throws {
        let gone = try HeaderRedirectMeasureTests.RecordingHost(body: Data(), contentType: "audio/x-caf")
        // Every ask is sent on to a port where nobody listens.
        gone.redirecting.withLock { $0 = "/net" }
        gone.redirect(to: try #require(URL(string: DeadTrack.address("gone.caf"))))
        try await gone.start()
        defer { gone.stop() }
        let sound = try tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: sound) }
        let answers = try HeaderRedirectMeasureTests.RecordingHost(body: try Data(contentsOf: sound), contentType: "audio/x-caf")
        try await answers.start()
        defer { answers.stop() }
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [("net/one.caf", 60)], chapters: [
            ABSChapter(id: 0, start: 0, end: 30, title: "One"), ABSChapter(id: 1, start: 30, end: 60, title: "Two"),
        ])
        source.port = gone.port
        let coordinator = CoordinatorRig.make(provider: source)
        coordinator.route = { _ in source }
        defer { coordinator.viewModel?.stop() }
        func item(_ id: String) -> LibraryItem {
            LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil), addedAt: nil)
        }
        let entry = ItemNamespace.chapterEntryId(bookId: "li_again-\(UUID().uuidString)", startMs: 30_000)
        coordinator.resolveBook = { item($0) }
        coordinator.orders.playLast(entry)
        try await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: item(entry))
            let model = try #require(coordinator.viewModel)
            try #require(model.player == nil && gone.recorded.count == 1, "the precondition: the first tap built nothing")
            model.sourceHint = nil

            await coordinator.open(item: item(entry))
            #expect(gone.recorded.count == 2, "the second tap asked \(gone.recorded.count - 1) times")
            #expect(model.sourceHint?.kind == .cannotPlay, "the second tap says nothing")
            #expect(coordinator.orders.contains(entry) && coordinator.orders.running == nil, "the chapter left Up Next unheard")

            source.port = answers.port
            await coordinator.open(item: item(entry))
            await waitFor { model.isPlaying && model.currentTime >= 30 }
            #expect(model.isPlaying && model.currentTime >= 30, "stands at \(model.currentTime)")
            #expect(coordinator.orders.running == entry, "the chapter does not run")
        }
    }

    /// What a person does between the press that loads the title again and
    /// the answer of its server.
    @Test("while the title is loaded again: a second press is the same start, a pause keeps it silent, and a press after the pause plays",
          .needsAudio, arguments: [["press"], ["pause"], ["press", "pause"], ["pause", "press"]])
    func theSecondLoadIsOne(meanwhile: [String]) async throws {
        let file = try tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let host = try HeaderRedirectMeasureTests.RecordingHost(body: try Data(contentsOf: file), contentType: "audio/x-caf", delay: 1.5)
        try await host.start()
        defer { host.stop() }
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [("net/one.caf", 60)])
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await source.fetchItemDetail(itemId: "unbuilt-\(UUID().uuidString)"))
        defer { model.stop() }
        try #require(model.player == nil, "the precondition: the load built nothing")
        source.port = host.port
        var starts = 0
        let hearing = model.playbackStarts.sink { starts += 1 }
        defer { hearing.cancel() }
        let press = Task { await model.playWithServerCheck() }
        await waitFor { !host.recorded.isEmpty }
        #expect(model.waitsOnTheStream, "the press shows nothing while the title is loaded")
        for step in meanwhile {
            if step == "pause" { model.pause() } else { await model.playWithServerCheck() }
        }
        await press.value
        let plays = meanwhile.last == "press"
        #expect(model.player != nil, "the title was not loaded again")
        #expect(starts == (plays ? 1 : 0) && model.isPlaying == plays, "\(starts) starts")
        #expect(host.recorded.filter { $0.contains("range: bytes=0-0") }.count == 1, "the stream was asked twice")
    }

    @Test("a jump on a title whose load built nothing loads it whole: it plays from there and writes its stand on the clock", .needsAudio)
    func aJumpLoadsTheTitleWhole() async throws {
        let file = try tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let host = try HeaderRedirectMeasureTests.RecordingHost(body: try Data(contentsOf: file), contentType: "audio/x-caf")
        try await host.start()
        defer { host.stop() }
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [("net/one.caf", 60)])
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await source.fetchItemDetail(itemId: "unbuilt-\(UUID().uuidString)"))
        defer { model.stop() }
        try #require(model.player == nil && model.syncTask == nil, "the precondition: the load built nothing")
        model.sourceHint = nil
        await model.seek(to: 20)
        #expect(model.sourceHint?.kind == .cannotPlay && model.player == nil, "a jump nobody answers says nothing")
        source.port = host.port
        await model.seek(to: 20)
        model.play()
        #expect(model.isPlaying && model.currentTime >= 20, "stands at \(model.currentTime)")
        #expect(model.syncTask != nil, "the title plays and writes no stand on the clock")
    }

    @Test("a chapter of Up Next in a title whose load built nothing stays an entry when the title is loaded again", .needsAudio)
    func aChapterEntryLoadsTheTitleFirst() async throws {
        let file = try tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let host = try HeaderRedirectMeasureTests.RecordingHost(body: try Data(contentsOf: file), contentType: "audio/x-caf")
        try await host.start()
        defer { host.stop() }
        let chapter = ABSChapter(id: 1, start: 30, end: 60, title: "Two")
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [("net/one.caf", 60)], chapters: [
            ABSChapter(id: 0, start: 0, end: 30, title: "One"), chapter,
        ])
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await source.fetchItemDetail(itemId: "unbuilt-\(UUID().uuidString)"))
        defer { model.stop() }
        try #require(model.player == nil, "the precondition: the load built nothing")
        source.port = host.port
        await model.startChapterEntry(chapter)
        #expect(model.player != nil && model.currentTime == 30, "stands at \(model.currentTime)")
        #expect(model.playsChapterEntry, "the load ended the entry, the book would play on")
    }

    /// The detail in the player is from the first open. The stand kept on
    /// the device is younger than it, and another device wrote since.
    @Test("a title loaded again asks the server before it writes the stand it kept, by a press and by a jump", .needsAudio, arguments: [true, false])
    func aSecondLoadAsksBeforeItWrites(byAPress: Bool) async throws {
        let file = try tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let host = try HeaderRedirectMeasureTests.RecordingHost(body: try Data(contentsOf: file), contentType: "audio/x-caf")
        try await host.start()
        defer { host.stop() }
        let nowMs = Date().timeIntervalSince1970 * 1000
        let title = detail([("second", 60)])
        func stand(_ position: Double, atMs: Double) -> LibraryItemDetail {
            LibraryItemDetail(id: title.id, media: title.media, userMediaProgress: MediaProgress(
                currentTime: position, duration: 60, progress: position / 60, isFinished: false, lastUpdate: atMs))
        }
        let source = MovingSource()
        source.capabilities = [.progressSync]
        source.streamAuthHeaders = ["Authorization": "Bearer one"]
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.syncQueue = SyncQueue(storage: SyncQueueRowStorage(database: OwnDatabase.make()))
        ListeningStore.record(title.id, position: 40, duration: 60, atMs: nowMs - 60_000)
        await model.load(item: stand(20, atMs: nowMs - 600_000))
        defer { model.stop() }
        try #require(model.player == nil && source.written.isEmpty, "the precondition: the load built nothing and wrote nothing")
        source.answer = stand(50, atMs: nowMs - 10_000)
        source.second = try #require(URL(string: "http://127.0.0.1:\(host.port)/one.caf"))
        if byAPress { await model.playWithServerCheck() } else { await model.seek(to: 10) }
        await waitFor { model.startSourceResolved }
        #expect(!source.written.contains(40), "the kept stand went over the other device's: \(source.written)")
        if byAPress { #expect(model.currentTime >= 50, "the other device's stand was not taken: \(model.currentTime)") }
        if !byAPress { #expect(model.currentTime < 20, "the jump did not stand: \(model.currentTime)") }
    }

    /// What a tap on a chapter of the book in the player does.
    @Test("a tap on a chapter of a paused book plays at once, while the server still takes the jump", .needsAudio)
    func aChapterTapDoesNotWaitForTheServer() async throws {
        let file = try tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let source = MovingSource()
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: detail([(file.path, 60)]))
        defer { model.stop() }
        source.holdsWrites = true
        defer { source.holdsWrites = false }
        await model.play(from: 30, caller: "witness")
        await waitFor { model.currentTime >= 30 }
        #expect(model.isPlaying && model.currentTime >= 30, "stands at \(model.currentTime)")
        #expect(!source.written.contains { $0 >= 30 }, "the precondition: the server has not taken the jump yet")
    }

    @Test("marked as played while its load had built nothing: the title shows it and is not loaded for it")
    func aMarkOnAnUnbuiltTitleStays() async throws {
        let host = try HeaderRedirectMeasureTests.RecordingHost(body: try HeaderRedirectMeasureTests.tone(), contentType: "audio/x-caf")
        try await host.start()
        defer { host.stop() }
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [("net/one.caf", 60)])
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await source.fetchItemDetail(itemId: "unbuilt-\(UUID().uuidString)"))
        defer { model.stop() }
        try #require(model.player == nil, "the precondition: the load built nothing")
        source.port = host.port
        await model.toggleFinished()
        #expect(model.isFinished && model.currentTime == 60, "the mark is gone, stands at \(model.currentTime)")
        #expect(host.recorded.isEmpty, "the title was loaded for a mark")
    }

    @Test("a load failure that stops playback stands still in the widget too")
    func aLoadFailureStopsTheWidget() async throws {
        let model = PlayerViewModel(provider: DeadAddressProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let words = HeldWords()
        words.hold(on: model)
        await model.load(item: detail([("dead.mp3", 60)]))
        defer { model.stop() }
        model.takesTheSession = {}
        model.play()
        await waitFor { !words.isEmpty }
        try #require(WidgetSnapshot.load()?.isPlaying == true, "the precondition: the widget shows it playing")
        words.release()
        try #require(!model.isPlaying, "the precondition: the failure stopped playback")
        #expect(WidgetSnapshot.load()?.isPlaying == false, "the widget runs on")
    }

    /// A later downloaded file that cannot load is dropped while the one
    /// before plays; at its start playback goes on from the server, no stop.
    @Test("a later broken local file: with network playback goes on from the server at its start", .needsAudio)
    func aLaterBrokenLocalFilePlaysOnFromTheServer() async throws {
        let first = try tone(seconds: 1)
        let server = try tone(seconds: 30)
        let broken = try brokenFile()
        defer {
            for url in [first, server, broken] { try? FileManager.default.removeItem(at: url) }
        }
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [1: broken] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: detail([(first.path, 1), (server.path, 30)]))
        model.play()
        var seen: PlayerViewModel.SourceHint?
        await waitFor {
            seen = seen ?? model.sourceHint
            return model.currentTime > 1.5 || model.sourceHint?.kind == .loadFailed
        }
        #expect(seen == .downloadUnreadable, "the hint names the download: \(String(describing: seen))")
        #expect(model.isPlaying && model.currentTime > 1.5, "playback went on past its start: \(model.currentTime)")
        #expect(!FileManager.default.fileExists(atPath: broken.path), "the failed file is dropped")
        model.stop()
    }

    /// The network as a switch the witness turns between the failure and
    /// the held point.
    final class NetworkSwitch { var online = true }

    /// The later file fails with network and is dropped for the server, then
    /// the network goes while the track before still plays. At the held
    /// point nothing can take over: playback holds with the offline hint,
    /// it does not claim to play on from the server.
    @Test("a later broken local file, and the network goes before its start: stop with the offline hint", .needsAudio)
    func aLaterBrokenLocalFileHoldsWhenTheNetworkLeft() async throws {
        // Long enough to turn the network off while it still plays.
        let first = try tone(seconds: 5)
        let server = try tone(seconds: 2)
        let broken = try brokenFile()
        defer {
            for url in [first, server, broken] { try? FileManager.default.removeItem(at: url) }
        }
        let network = NetworkSwitch()
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [1: broken] },
                                    isOnline: { network.online }, stats: OwnStats.make())
        await model.load(item: detail([(first.path, 5), (server.path, 2)]))
        model.play()
        await waitFor { !FileManager.default.fileExists(atPath: broken.path) }
        #expect(!FileManager.default.fileExists(atPath: broken.path), "the precondition: the file failed with network and was dropped")
        #expect(model.currentTime < 5, "the precondition: the track before still plays: \(model.currentTime)")
        network.online = false
        await waitFor { model.sourceHint == .downloadUnreadableOffline || model.currentTime > 5.5 }
        #expect(model.sourceHint == .downloadUnreadableOffline,
                "without network the held point says so: \(String(describing: model.sourceHint))")
        #expect(!model.isPlaying, "playback holds")
        #expect(abs(model.currentTime - 5) < 0.01, "at the start of the failed file: \(model.currentTime)")
        model.stop()
    }

    /// One attempt per track: the server copy fails too. The track streams
    /// by then, so the network hint stands, and nothing builds it again by
    /// itself.
    @Test("a local file and its server fail: after the one attempt the network hint, no loop")
    func oneAttemptThenTheNetworkHint() async throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("loadfail-missing-\(UUID().uuidString).caf")
        var hints: [PlaybackNotice.Kind] = []
        let model = PlayerViewModel(provider: MixedProvider(), localTracks: { _ in [0: missing] }, isOnline: { true }, stats: OwnStats.make())
        let hearing = model.$sourceHint.sink { if let hint = $0 { hints.append(hint.kind) } }
        defer { hearing.cancel() }
        await model.load(item: detail([("dead.mp3", 3)]))
        model.takesTheSession = {}
        model.play()
        await waitFor { model.sourceHint?.kind == .loadFailed }
        #expect(model.sourceHint?.kind == .loadFailed, "after the one try the stream failure says so: \(String(describing: model.sourceHint))")
        #expect(!model.isPlaying, "playback stops")
        // Only an item in the queue can fail and start the next attempt.
        #expect(model.player?.items().isEmpty == true, "the failed track still waits in the queue")
        #expect(hints.filter { $0 == .loadFailed }.count == 1, "the track was tried again after its one attempt: \(hints)")
        model.stop()
    }

    /// A local file that fails while playing without network keeps its way
    /// to the server: the retry re-read the same file. Failing again at
    /// load with network, it plays on from the server instead of being
    /// unavailable with the sentence that it would play from the server.
    @Test("a file that failed without network plays from the server on the next failure with network")
    func anOfflineRetryKeepsTheWayToTheServer() {
        var attempts = FailedLoad.TrackAttempts()
        let offline = attempts.failedWhilePlaying(3, online: false)
        #expect(offline.spent == false && offline.dropFile == false, "offline: a retry on the same file, nothing dropped")
        #expect(!attempts.hadItsWayToTheServer(3))
        #expect(FailedLoad.localFallback(fromLocalFile: true, retried: attempts.hadItsWayToTheServer(3), online: true) == .stream,
                "with network the file now plays on from the server")
        attempts.sentToServerOnLoad(3)
        #expect(attempts.hadItsWayToTheServer(3))
        #expect(FailedLoad.localFallback(fromLocalFile: true, retried: attempts.hadItsWayToTheServer(3), online: true) == .unavailable,
                "a second time is unavailable, no loop")

        var online = FailedLoad.TrackAttempts()
        let first = online.failedWhilePlaying(1, online: true)
        #expect(first.spent == false && first.dropFile == true, "with network the file is dropped at once")
        #expect(online.hadItsWayToTheServer(1))
        let second = online.failedWhilePlaying(1, online: true)
        #expect(second.spent, "the one retry is spent, playback stops")
        let other = online.failedWhilePlaying(2, online: false)
        #expect(other.spent == false, "each track has its own retry")
    }
}
#endif
