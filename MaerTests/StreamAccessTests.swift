// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Combine
import Foundation
import Network
import os
import Testing
@testable import Maer

/// A stream whose access expires while it plays: the title goes on at the
/// same place with the renewed access, after a jump, a wait on the stream,
/// a pause and a change of file, as often as the access expires.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(5)), .ownStores)
struct StreamAccessTests {
    /// A server of long WAV files that takes only the access it holds now.
    /// An answer under way when the access changes goes on, as measured at
    /// Audiobookshelf 3.0, unless `cutsAtExpiry`. The files are made as they
    /// are sent, so an hour of sound needs no memory, and they are sent at
    /// `bytesPerSecond`, so a far place is not in the player's buffer.
    /// Unchecked because one lock guards what changes.
    nonisolated final class ExpiringHost: @unchecked Sendable {
        struct Asked: Sendable {
            let path: String; let access: String; let from: Int; let status: Int
            /// The question for the end of the redirects, asked before a
            /// stream is built; the player itself never asks one byte.
            let endAsk: Bool
        }

        static let rate = 8_000
        private static let heldAt = 44 + 2 * rate * 2
        let seconds: Int
        private let bytesPerSecond: Int
        private let cutsAtExpiry: Bool
        /// Sends only the first two seconds of a later file until the access
        /// changes, so it is ready and never whole, however busy the machine
        /// is. The player looks at the end of a file before it is ready; that
        /// is answered.
        private let holdsLaterFiles: Bool
        /// The time before every answer begins, as at a slow server.
        private let delay: Double
        private let listener: NWListener
        private let lock = NSLock()
        private var accepted = "a1"
        private var silent = false
        private var asked: [Asked] = []
        private var open: [ObjectIdentifier: NWConnection] = [:]
        /// Every connection it took, ended at `stop()`, also one that arrives
        /// while it stops.
        private let connections = OpenConnections()
        private(set) var port: UInt16 = 0

        init(seconds: Int, bytesPerSecond: Int, cutsAtExpiry: Bool = false, holdsLaterFiles: Bool = false,
             delay: Double = 0) throws {
            self.seconds = seconds
            self.bytesPerSecond = bytesPerSecond
            self.cutsAtExpiry = cutsAtExpiry
            self.holdsLaterFiles = holdsLaterFiles
            self.delay = delay
            listener = try LoopbackListener.make()
        }

        var requests: [Asked] { lock.withLock { asked } }
        /// The file requests answered with bytes for this access.
        func served(_ access: String, _ path: String = "/book.wav") -> Int {
            requests.filter { $0.access == access && $0.path == path && $0.status == 206 }.count
        }
        /// Whether a build was begun since the host fell silent: its question
        /// for the end comes first and stays without an answer.
        var buildBegunInSilence: Bool { requests.contains { $0.status == 0 && $0.endAsk } }
        /// The access every file but the first takes, when it is another one.
        func laterFilesTake(_ access: String) { lock.withLock { later = access } }
        private var later: String?
        /// The access from now on; the one before is refused.
        func expire(to access: String) {
            let cut = lock.withLock { () -> [NWConnection] in
                accepted = access
                defer { if cutsAtExpiry { open = [:] } }
                return cutsAtExpiry ? Array(open.values) : []
            }
            cut.forEach { $0.cancel() }
        }
        var holds: String { lock.withLock { later ?? accepted } }
        /// From now on no request is answered, and what is under way ends,
        /// unless `cutting` is false.
        func fallSilent(cutting: Bool = true) {
            let cut = lock.withLock { () -> [NWConnection] in
                silent = true
                guard cutting else { return [] }
                defer { open = [:] }
                return Array(open.values)
            }
            cut.forEach { $0.cancel() }
        }

        /// Requests are answered again; those taken in silence stay without one.
        func answersAgain() { lock.withLock { silent = false } }

        func start() async throws {
            listener.newConnectionHandler = { [weak self, connections] connection in
                connections.hold(connection)
                connection.start(queue: .global())
                self?.read(connection)
            }
            port = try await withCheckedThrowingContinuation { continuation in
                let once = OSAllocatedUnfairLock(initialState: false)
                listener.stateUpdateHandler = { [listener] state in
                    let first = once.withLock { done in
                        let was = done
                        if case .ready = state { done = true } else if case .failed = state { done = true }
                        return !was && done
                    }
                    if first, case .ready = state { continuation.resume(returning: listener.port?.rawValue ?? 0) }
                    if first, case .failed(let error) = state { continuation.resume(throwing: error) }
                }
                listener.start(queue: .global())
            }
        }

        func stop() {
            listener.cancel()
            connections.end()
        }

        private var size: Int { 44 + seconds * Self.rate * 2 }

        private var header: Data {
            var data = Data()
            func word(_ value: Int) { withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) } }
            func half(_ value: Int) { withUnsafeBytes(of: UInt16(value).littleEndian) { data.append(contentsOf: $0) } }
            data.append(contentsOf: Array("RIFF".utf8)); word(size - 8); data.append(contentsOf: Array("WAVEfmt ".utf8))
            word(16); half(1); half(1); word(Self.rate); word(Self.rate * 2); half(2); half(16)
            data.append(contentsOf: Array("data".utf8)); word(size - 44)
            return data
        }

        private func bytes(_ range: Range<Int>) -> Data {
            let head = header
            var data = Data(count: range.count)
            for place in range where place < 44 { data[place - range.lowerBound] = head[place] }
            return data
        }

        private func read(_ connection: NWConnection) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [self] data, _, _, _ in
                let head = String(decoding: data ?? Data(), as: UTF8.self)
                let lines = head.components(separatedBy: "\r\n")
                func value(_ name: String) -> String? {
                    lines.first { $0.lowercased().hasPrefix(name + ":") }?.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces)
                }
                let path = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                let access = (value("authorization") ?? "").replacingOccurrences(of: "Bearer ", with: "")
                let endAsk = value("range") == "bytes=0-0"
                let bounds = (value("range") ?? "bytes=0-").replacingOccurrences(of: "bytes=", with: "")
                    .split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
                let from = bounds.first.flatMap { $0 } ?? 0
                let to = min((bounds.count > 1 ? bounds[1] : nil) ?? size - 1, size - 1)
                let (isQuiet, taken) = lock.withLock { () -> (Bool, Bool) in
                    let taken = access == (path.hasSuffix("-0.wav") ? accepted : later ?? accepted)
                    asked.append(Asked(path: path, access: access, from: from, status: silent ? 0 : (taken ? 206 : 401), endAsk: endAsk))
                    if taken, !silent { open[ObjectIdentifier(connection)] = connection }
                    return (silent, taken)
                }
                if isQuiet { return }
                guard taken, from <= to else {
                    let answer = "HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
                    return
                }
                let answer = "HTTP/1.1 206 Partial Content\r\nContent-Type: audio/wav\r\nAccept-Ranges: bytes\r\nContent-Range: bytes \(from)-\(to)/\(size)\r\nContent-Length: \(to - from + 1)\r\nConnection: close\r\n\r\n"
                let begins: @Sendable () -> Void = { [self] in
                    connection.send(content: Data(answer.utf8), completion: .contentProcessed { [self] error in
                        let held = holdsLaterFiles && access == "a1" && !path.hasSuffix("-0.wav") && from < Self.heldAt
                        if error == nil { send(connection, from: from, to: to, holdAt: held ? Self.heldAt : nil) }
                    })
                }
                if delay > 0 { DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: begins) } else { begins() }
            }
        }

        private func send(_ connection: NWConnection, from: Int, to: Int, holdAt: Int?) {
            if let holdAt, from >= holdAt { return }
            guard from <= to else {
                _ = lock.withLock { open.removeValue(forKey: ObjectIdentifier(connection)) }
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { connection.cancel() }
                return
            }
            let end = min(to + 1, from + bytesPerSecond / 10)
            connection.send(content: bytes(from..<end), completion: .contentProcessed { [self] error in
                if error == nil {
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { [self] in send(connection, from: end, to: to, holdAt: holdAt) }
                }
            })
        }
    }

    /// A source at that host, holding an access as an Audiobookshelf client
    /// does: asked to confirm it, it takes the one the host holds.
    final class ExpiringSource: AudioProvider {
        let host: ExpiringHost
        var access = "a1"
        var confirmed = 0
        /// Whether a confirmation reaches the server and renews.
        var renews = true
        /// Holds a confirmation until it is false.
        var held = false
        init(_ host: ExpiringHost) { self.host = host }
        var providerId: String { "expiring" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { ["Authorization": "Bearer \(access)"] }
        func confirmAccess() async {
            confirmed += 1
            while held { try? await Task.sleep(for: .milliseconds(20)) }
            if renews { access = host.holds }
        }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [Maer.LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw NSError(domain: "expiring", code: 404) }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { URL(string: "http://127.0.0.1:\(host.port)\(contentPath)") }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    private func waitFor(_ condition: () -> Bool, seconds: Double = 20) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// The title of `parts` files at the host, playing.
    private func playing(_ host: ExpiringHost, parts: Int = 1, onTheDevice: [Int: URL] = [:]) async throws -> (PlayerViewModel, ExpiringSource) {
        let paths = parts == 1 ? ["/book.wav"] : (0..<parts).map { "/part-\($0).wav" }
        let length = Double(host.seconds)
        let detail = LibraryItemDetail(
            id: "expiring-\(UUID().uuidString)",
            media: LibraryItemMedia(metadata: nil, duration: length * Double(parts), chapters: nil,
                                    tracks: paths.enumerated().map { index, path in
                                        ABSAudioTrack(index: index, startOffset: Double(index) * length, duration: length,
                                                      contentUrl: path, metadata: nil)
                                    }),
            userMediaProgress: nil)
        let source = ExpiringSource(host)
        let model = PlayerViewModel(provider: source, localTracks: { _ in onTheDevice }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: detail)
        model.play()
        await waitFor { (model.player?.currentTime().seconds ?? 0) > 0.5 }
        try #require((model.player?.currentTime().seconds ?? 0) > 0.5, "not measured: playback never started")
        return (model, source)
    }

    /// The looks and asks of the player in a tenth of the app's time, from
    /// here on: the start of a stream takes a second itself and asks nobody.
    private func hastens(_ model: PlayerViewModel) { model.accessPace = StreamAccess.Pace(unit: .milliseconds(100)) }

    /// Whether the title runs on past `place`.
    private func runsPast(_ model: PlayerViewModel, _ place: Double, seconds: Double = 20) async -> Bool {
        await waitFor({ model.isPlaying && model.currentTime > place + 1 && model.currentTime < place + 60
            && model.player?.timeControlStatus == .playing }, seconds: seconds)
        return model.isPlaying && model.currentTime > place + 1 && model.currentTime < place + 60
    }

    private func longBook(cutsAtExpiry: Bool = false, bytesPerSecond: Int = 400_000) async throws -> ExpiringHost {
        let host = try ExpiringHost(seconds: 3600, bytesPerSecond: bytesPerSecond, cutsAtExpiry: cutsAtExpiry)
        try await host.start()
        return host
    }

    // MARK: The rule

    @Test("the rule: only a sign-in that changed since the stream was built builds it anew")
    func theRule() {
        let a = ["Authorization": "Bearer a"], b = ["Authorization": "Bearer b"]
        #expect(StreamAccess.changed(built: a, now: b))
        #expect(!StreamAccess.changed(built: a, now: a))
        #expect(!StreamAccess.changed(built: nil, now: b), "a file, a station, a free source was built without a sign-in")
        #expect(!StreamAccess.changed(built: [:], now: b))
        #expect(!StreamAccess.changed(built: a, now: nil), "a sign-in that cannot be read now is unknown, not changed")
        #expect(!StreamAccess.changed(built: a, now: [:]), "signed out: nothing to build it with")
    }

    /// The cases below hand a shorter pace in; this one holds the app's own.
    @Test("the app looks every two seconds and asks after 2, 10, 30 and then every 60")
    func theAppsPace() {
        let pace = StreamAccess.Pace()
        #expect(pace.look == .seconds(2))
        #expect((0..<5).map { pace.wait(beforeAsk: $0) } == [.seconds(2), .seconds(10), .seconds(30), .seconds(60), .seconds(60)])
    }

    // MARK: One long file

    @Test("a jump after a renewal plays at its target with the renewed access", .needsAudio)
    func aJumpAfterARenewal() async throws {
        let host = try await longBook()
        defer { host.stop() }
        let (model, source) = try await playing(host)
        let before = try #require(model.player?.currentItem)
        host.expire(to: "a2")
        source.access = "a2"
        await model.seek(to: 2800)
        #expect(model.player?.currentItem !== before, "the jump left the stream with the access before; only a wait would build it anew")
        #expect(await runsPast(model, 2800), "stands at \(model.currentTime)")
        #expect(host.served("a2") > 0, "\(host.requests.suffix(4))")
        model.stop()
    }

    @Test("a jump while the access has expired and nobody renewed it: the wait renews it, and it plays", .needsAudio)
    func aJumpBeforeTheRenewal() async throws {
        let host = try await longBook()
        defer { host.stop() }
        let (model, source) = try await playing(host)
        hastens(model)
        host.expire(to: "a2")
        await model.seek(to: 2800)
        #expect(await runsPast(model, 2800), "stands at \(model.currentTime)")
        #expect(source.confirmed > 0 && host.served("a2") > 0)
        model.stop()
    }

    @Test("the same title goes on after three expiries, each met by a jump", .needsAudio)
    func threeExpiries() async throws {
        let host = try await longBook()
        defer { host.stop() }
        let (model, _) = try await playing(host)
        hastens(model)
        for (round, place) in [2800.0, 600, 1900].enumerated() {
            host.expire(to: "a\(round + 2)")
            await model.seek(to: place)
            #expect(await runsPast(model, place), "expiry \(round + 1): stands at \(model.currentTime)")
        }
        #expect(host.served("a4") > 0)
        model.stop()
    }

    @Test("playing on, the stream asks its next range after the expiry: it goes on at the same place", .needsAudio)
    func theNextRangeAfterTheExpiry() async throws {
        let host = try await longBook(cutsAtExpiry: true, bytesPerSecond: 32_000)
        defer { host.stop() }
        let (model, _) = try await playing(host)
        hastens(model)
        host.expire(to: "a2")
        await waitFor { host.served("a2") > 0 }
        #expect(host.served("a2") > 0, "nothing was asked with the renewed access: \(host.requests.suffix(4))")
        let place = model.currentTime
        #expect(await runsPast(model, place) && place < 60, "stands at \(model.currentTime)")
        model.stop()
    }

    @Test("a play after a pause across the expiry builds the stream with the renewed access", .needsAudio)
    func aPlayAfterAPause() async throws {
        let host = try await longBook()
        defer { host.stop() }
        let (model, source) = try await playing(host)
        model.pause()
        let place = model.currentTime
        host.expire(to: "a2")
        source.access = "a2"
        model.play()
        await waitFor { host.served("a2") > 0 }
        #expect(host.served("a2") > 0, "\(host.requests.suffix(4))")
        #expect(await runsPast(model, place), "stands at \(model.currentTime)")
        model.stop()
    }

    // MARK: Many files

    @Test("a book of many files crosses into files built before the expiry, and ends its queue nowhere between", .needsAudio)
    func manyFiles() async throws {
        let host = try ExpiringHost(seconds: 4, bytesPerSecond: 32_000)
        try await host.start()
        defer { host.stop() }
        let (model, _) = try await playing(host, parts: 3)
        hastens(model)
        host.expire(to: "a2")
        await waitFor({ model.currentTime > 5 }, seconds: 30)
        #expect(model.isPlaying && model.currentTime > 5, "stands at \(model.currentTime)")
        host.expire(to: "a3")
        await waitFor({ model.currentTime > 9 }, seconds: 30)
        #expect(model.isPlaying && model.currentTime > 9, "stands at \(model.currentTime)")
        // The files are small: one may be loaded whole before an expiry. At
        // least one later file met it, or nothing was measured.
        #expect(host.requests.contains { $0.path != "/part-0.wav" && $0.status == 401 }, "not measured: no later file was refused")
        model.stop()
    }

    /// The seconds of a file that is played to its end.
    private static let shortFile = 7.0

    /// The next file is ready before its turn, and its stream breaks off.
    /// Measured on iOS 18.6 and 27: at its turn the player may still say it
    /// plays, the item has no error, and the time stands. With no renewed
    /// access the host answers nothing more, as a network that is gone.
    private func readyAndBroken(renewed access: String?, onTheDevice: [Int: URL] = [:]) async throws -> (ExpiringHost, PlayerViewModel, ExpiringSource) {
        let host = try ExpiringHost(seconds: Int(Self.shortFile), bytesPerSecond: 64_000, cutsAtExpiry: true, holdsLaterFiles: true)
        try await host.start()
        let (model, source) = try await playing(host, parts: 2, onTheDevice: onTheDevice)
        func next() -> AVPlayerItem? { model.player?.items().dropFirst().first }
        await waitFor { next()?.status == .readyToPlay }
        let loaded = next()?.loadedTimeRanges.map(\.timeRangeValue.duration.seconds).reduce(0, +) ?? 0
        try #require(next()?.status == .readyToPlay && loaded < Self.shortFile && model.currentTime < Self.shortFile,
                     "not measured: the next file was not ready before its turn, or whole already: \(loaded) s")
        if let access { host.expire(to: access) } else { host.fallSilent() }
        return (host, model, source)
    }

    @Test("a ready file whose stream breaks off with the expiry plays from its start at its turn", .needsAudio)
    func aReadyFileRefusedAfter() async throws {
        let (host, model, source) = try await readyAndBroken(renewed: "a2")
        defer { host.stop() }
        // Heard, not looked at: the first place shown in the next file is its start.
        var first = 0.0
        let heard = model.clock.$time.sink { if first < Self.shortFile { first = $0 } }
        defer { heard.cancel() }
        await waitFor { model.currentTime > Self.shortFile + 4 }
        #expect(first < Self.shortFile + 1.1, "the start of the file was passed over: \(first)")
        #expect(model.isPlaying && model.currentTime > Self.shortFile + 4, "stands at \(model.currentTime)")
        #expect(host.served("a2", "/part-1.wav") > 0, "\(host.requests.suffix(4))")
        #expect(source.confirmed == 1, "asked \(source.confirmed) times, while it played as well")
        #expect(!model.waitsOnTheStream, "still said to wait")
        model.stop()
    }

    @Test("a book whose first file lies on the device goes over to a stream that breaks off, and plays on", .needsAudio)
    func aStreamAfterAFileOnTheDevice() async throws {
        let first = try TickWorkTests().tone(seconds: Self.shortFile)
        defer { try? FileManager.default.removeItem(at: first) }
        let (host, model, _) = try await readyAndBroken(renewed: "a2", onTheDevice: [0: first])
        hastens(model)
        defer { host.stop() }
        await waitFor({ model.currentTime > Self.shortFile + 4 }, seconds: 30)
        #expect(model.isPlaying && model.currentTime > Self.shortFile + 4, "stands at \(model.currentTime)")
        #expect(!host.requests.contains { $0.path == "/part-0.wav" }, "not measured: the first file came from the host")
        model.stop()
    }

    @Test("a stand that no expiry caused is shown as a wait and builds nothing; a pause ends it", .needsAudio)
    func aStandWithTheSameAccess() async throws {
        let (host, model, source) = try await readyAndBroken(renewed: nil)
        hastens(model)
        defer { host.stop() }
        let stream = try #require(model.player?.items().last)
        await waitFor { model.waitsOnTheStream && source.confirmed > 0 }
        #expect(model.waitsOnTheStream && source.confirmed > 0, "the player says it plays, and nobody asked: at \(model.currentTime)")
        // No event says that no build begins.
        try await Task.sleep(for: .seconds(1))
        #expect(!host.buildBegunInSilence, "the stream was being built anew with the same access")
        #expect(model._testQueuedTracks() == [1] && model.player?.currentItem === stream, "the stream was built anew: \(model._testQueuedTracks())")
        let place = model.currentTime
        model.pause()
        await waitFor { !model.waitsOnTheStream }
        #expect(!model.waitsOnTheStream && abs(model.currentTime - place) < 0.5, "at \(model.currentTime), stood at \(place)")
        model.stop()
    }

    /// A jump into another file builds a queue whose files are all refused at
    /// once. Measured at Audiobookshelf 3.0.0: playback stopped, and the
    /// place went to the start of a file far behind the target.
    @Test("a jump into another file after the expiry plays at its target, and no other place is shown", .needsAudio,
          arguments: [310.0, 130.0])
    func aJumpAcrossFiles(target: Double) async throws {
        let host = try ExpiringHost(seconds: 60, bytesPerSecond: 64_000)
        try await host.start()
        defer { host.stop() }
        let (model, source) = try await playing(host, parts: 8)
        // Every file is planned before the expiry, as after a long listening.
        for index in 0..<8 { model._testPlanWindow(from: index) }
        await model._testPlansSettled()
        await model.seek(to: 200)
        await waitFor { model.currentTime > 200.5 }
        host.expire(to: "a2")
        await model.seek(to: target)
        var shown: ClosedRange<Double> = model.currentTime...model.currentTime
        // Playing past the target, one and a half more seconds show whether a later
        // file still moves the place; without playing the whole time runs.
        var end = Date().addingTimeInterval(10)
        var plays = false
        while Date() < end {
            shown = min(shown.lowerBound, model.currentTime)...max(shown.upperBound, model.currentTime)
            if !plays, model.isPlaying, model.currentTime > target + 1 {
                plays = true
                end = min(end, Date().addingTimeInterval(1.5))
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(host.requests.contains { $0.status == 401 }, "not measured: nothing was refused")
        #expect(model.isPlaying && model.currentTime > target + 1, "stands at \(model.currentTime)")
        #expect(shown.lowerBound >= target - 1 && shown.upperBound < target + 15, "shown \(shown)")
        // One ask per queue: the answer for a later file must not decide where
        // playback goes on.
        #expect(source.confirmed == 1, "asked \(source.confirmed) times")
        model.stop()
    }

    @Test("a jump into another file with an access nobody renews stops at its target", .needsAudio)
    func aJumpAcrossFilesWithoutARenewal() async throws {
        let host = try ExpiringHost(seconds: 60, bytesPerSecond: 64_000)
        try await host.start()
        defer { host.stop() }
        let (model, source) = try await playing(host, parts: 8)
        for index in 0..<8 { model._testPlanWindow(from: index) }
        await model._testPlansSettled()
        source.renews = false
        host.expire(to: "a2")
        await model.seek(to: 130)
        await waitFor { !model.isPlaying }
        // No event says that no later file moves the place any more.
        try await Task.sleep(for: .seconds(3))
        #expect(!model.isPlaying, "still said to play")
        #expect(abs(model.currentTime - 130) < 1.5, "stands at \(model.currentTime)")
        model.stop()
    }

    @Test("a later file refused ahead of its turn joins the queue again with the renewed access", .needsAudio)
    func aLaterFileRefusedAhead() async throws {
        let host = try ExpiringHost(seconds: 12, bytesPerSecond: 64_000)
        try await host.start()
        defer { host.stop() }
        // Refused from its first request on: the file never becomes ready.
        host.laterFilesTake("a2")
        let (model, _) = try await playing(host, parts: 3)
        // The question for the end of the file goes out with the renewed
        // access as well, before the file is back in the queue: both are
        // waited for.
        await waitFor {
            host.requests.contains { $0.path == "/part-1.wav" && $0.access == "a2" } && model._testQueuedTracks() == [0, 1, 2]
        }
        #expect(host.requests.contains { $0.path == "/part-1.wav" && $0.access == "a2" }, "\(host.requests.suffix(5))")
        #expect(model.isPlaying && model.currentTime < 12 && model._testQueuedTracks() == [0, 1, 2], "\(model._testQueuedTracks())")
        model.stop()
    }

    // MARK: What stays

    @Test("a stream built anew keeps the speed, the sleep timer and the place", .needsAudio)
    func whatStays() async throws {
        let host = try await longBook()
        defer { host.stop() }
        let (model, source) = try await playing(host)
        let before = try #require(model.player?.currentItem)
        model.setPlaybackRate(1.5)
        model.startSleepTimer(minutes: 30, remember: false)
        host.expire(to: "a2")
        source.access = "a2"
        await model.seek(to: 2800)
        #expect(model.player?.currentItem !== before, "not measured: the stream was not built anew")
        #expect(model.currentTime >= 2799 && model.currentTime < 2830, "\(model.currentTime)")
        #expect(model.player?.rate == 1.5 && model.playbackRate == 1.5)
        #expect((model.sleepTimerRemaining ?? 0) > 1700)
        model.stop()
    }

    /// A place shown for a moment would be recorded and travel as a stand.
    @Test("while a waiting stream is built anew no other place is shown than the one it stood at", .needsAudio)
    func noOtherPlaceIsShown() async throws {
        let host = try await longBook()
        defer { host.stop() }
        let (model, _) = try await playing(host)
        hastens(model)
        host.expire(to: "a2")
        await model.seek(to: 2800)
        var lowest = model.currentTime
        // The stream built anew plays past the place: one more second, then
        // the way is over; without playing the whole time runs.
        var end = Date().addingTimeInterval(12)
        var plays = false
        while Date() < end {
            lowest = min(lowest, model.currentTime)
            if !plays, host.served("a2") > 0, model.isPlaying, model.currentTime > 2801 {
                plays = true
                end = min(end, Date().addingTimeInterval(1))
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(host.served("a2") > 0, "not measured: the stream was never built anew")
        #expect(lowest >= 2799, "\(lowest) was shown on the way")
        model.stop()
    }

    @Test("a wait whose access still holds builds nothing anew and asks the source only now and then", .needsAudio)
    func aWaitWithTheSameAccess() async throws {
        let host = try await longBook()
        defer { host.stop() }
        let (model, source) = try await playing(host)
        host.fallSilent()
        let before = try #require(model.player?.currentItem)
        hastens(model)
        // The system's player gives a jump at a silent host back only after
        // fifteen seconds; the wait shows before.
        let jump = Task { await model.seek(to: 2800) }
        await waitFor { model.waitsOnTheStream && source.confirmed > 0 }
        // No event says that no queue is built: the second ask falls into
        // this window, the one after it does not.
        try await Task.sleep(for: .seconds(2))
        #expect(!host.buildBegunInSilence, "the stream was being built anew with the same access")
        #expect(model.player?.currentItem === before, "the stream was built anew with the same access")
        #expect(source.confirmed > 0, "not measured: the source was never asked")
        #expect(source.confirmed <= 3, "asked \(source.confirmed) times in two seconds and more")
        #expect(model.waitsOnTheStream, "the wait is not shown")
        model.stop()
        await jump.value
    }

    @Test("a renewed access the server refuses as well stops with a hint, never a silent playing", .needsAudio)
    func aRenewedAccessRefusedAsWell() async throws {
        let host = try await longBook()
        defer { host.stop() }
        let (model, source) = try await playing(host)
        hastens(model)
        host.expire(to: "never")
        source.renews = false
        source.access = "a2"
        await model.seek(to: 2800)
        await waitFor { !model.isPlaying }
        #expect(!model.isPlaying && model.sourceHint != nil, "playing \(model.isPlaying) hint \(String(describing: model.sourceHint))")
        let asked = host.requests.count
        // No event says that no further request comes.
        try await Task.sleep(for: .seconds(1.5))
        #expect(host.requests.count <= asked + 2, "it asks on and on")
        model.stop()
    }

    /// What the person does while the source is asked.
    nonisolated enum Meanwhile: CaseIterable, Sendable { case pause, stop, jump }

    @Test("a pause, a stop or another place while the source is asked wins: nothing is built for the place before", .needsAudio,
          arguments: Meanwhile.allCases)
    func aPauseWhileTheSourceIsAsked(meanwhile: Meanwhile) async throws {
        let host = try await longBook()
        defer { host.stop() }
        let (model, source) = try await playing(host)
        defer { source.held = false }
        hastens(model)
        source.held = true
        host.expire(to: "a2")
        await model.seek(to: 2800)
        await waitFor { source.confirmed > 0 }
        try #require(source.confirmed > 0, "not measured: the source was never asked")
        let before = model.player?.currentItem
        switch meanwhile {
        case .pause: model.pause()
        case .stop: model.stop()
        case .jump: await model.seek(to: 600)
        }
        source.held = false
        if meanwhile == .jump {
            #expect(await runsPast(model, 600), "stands at \(model.currentTime)")
        } else {
            // No event says that the answer built nothing.
            try await Task.sleep(for: .seconds(1))
            #expect(!model.isPlaying && host.served("a2") == 0, "a title that was left asked for its stream again")
            #expect(model.player?.currentItem === (meanwhile == .pause ? before : nil), "a title that was left was built anew")
            #expect((model.player?.rate ?? 0) == 0)
        }
        model.stop()
    }

    @Test("an access that does not change: a jump in the file moves the stream and builds nothing", .needsAudio)
    func aLongLivedAccess() async throws {
        let host = try await longBook()
        defer { host.stop() }
        let (model, source) = try await playing(host)
        let before = try #require(model.player?.currentItem)
        await model.seek(to: 2800)
        #expect(await runsPast(model, 2800))
        #expect(model.player?.currentItem === before && source.confirmed <= 1)
        model.stop()
    }

    // MARK: The fence

    @Test("Fence: the change of a stream's access is judged in one place, and a queue built for it asks its plans anew", .needsTheSources)
    func oneJudge() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let player = try SourceTree.text(root.appendingPathComponent("Sources/ViewModels/PlayerViewModel.swift"))
        #expect(player.components(separatedBy: "StreamAccess.changed(").count == 2, "one judge")
        #expect(player.components(separatedBy: "dropPlansOfChangedAccess()").count >= 4, "a plan holds the access it was asked with: the jump, the rebuild and the later files drop it")
    }
}
#endif
