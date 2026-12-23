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
    @Test("a later file that fails only after the end of the file before it stops at its start, never in the file behind it", .needsAudio)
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
        var furthest = 0.0
        await waitFor({
            furthest = max(furthest, model.currentTime)
            return model.sourceHint?.kind == .loadFailed
        }, seconds: 20)
        #expect(Date().timeIntervalSince(started) > 1.5,
                "the precondition: the failure came after the track before had ended")
        #expect(model.sourceHint?.kind == .loadFailed, "the late failure says so: \(String(describing: model.sourceHint))")
        #expect(!model.isPlaying, "playback stops at the failed track")
        #expect(abs(model.currentTime - 1) < 0.01, "the position is the start of the failed track: \(model.currentTime)")
        #expect(furthest < 2, "the position never reached the track behind it: \(furthest)")
        // Nothing can move the held position any more: no item from the
        // failed track on waits in the queue and the player runs at no rate.
        // The track before may still stand there at its end.
        #expect(model._testQueuedTracks().allSatisfy { $0 < 1 }, "the track behind the failed one still waits to play: \(model._testQueuedTracks())")
        #expect(model.player?.rate == 0, "the player still runs")
        model.stop()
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
