// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Network
import os
@testable import Maer

/// A host that stops answering ends its downloads instead of holding them
/// for days, while a host that answers slowly keeps all of its downloads,
/// also the ones the session queues behind its six connections.
@MainActor
struct DownloadSilenceTests {
    // MARK: - The rule

    @Test("the rule: silent for the limit, while the app was watching and a network was there")
    func theRule() {
        let start = Date(timeIntervalSince1970: 1_000)
        var silence = DownloadSilence(limit: 120, maxGap: 45)
        silence.began("a", at: start)
        #expect(silence.tick(at: start + 15, online: true).isEmpty, "the first look only arms the watch")
        var at = start + 15
        while at < start + 135 { at += 15; _ = silence.tick(at: at, online: true) }
        #expect(silence.tick(at: start + 150, online: true) == ["a"], "silent for two minutes while watched")

        // A byte keeps the host alive.
        var heard = DownloadSilence(limit: 120, maxGap: 45)
        heard.began("a", at: start)
        for step in 1...12 {
            if step == 6 { heard.heard("a", at: start + 90) }
            #expect(heard.tick(at: start + Double(step) * 15, online: true).isEmpty, "a byte at 90 s, silent at \(step * 15) s")
        }

        // Offline the clock starts again.
        var offline = DownloadSilence(limit: 120, maxGap: 45)
        offline.began("a", at: start)
        for step in 1...8 { _ = offline.tick(at: start + Double(step) * 15, online: true) }
        _ = offline.tick(at: start + 135, online: false)
        #expect(offline.tick(at: start + 150, online: true).isEmpty, "the network came back 15 s ago")

        // The app was suspended: the session may have loaded meanwhile.
        var suspended = DownloadSilence(limit: 120, maxGap: 45)
        suspended.began("a", at: start)
        _ = suspended.tick(at: start + 15, online: true)
        #expect(suspended.tick(at: start + 615, online: true).isEmpty, "last byte 10 min ago, the app active again for one look")
        #expect(suspended.tick(at: start + 620, online: true).isEmpty, "the app active for 5 s")

        // A watched host keeps its clock when another download to it starts.
        var second = DownloadSilence(limit: 120, maxGap: 45)
        second.began("a", at: start)
        _ = second.tick(at: start + 15, online: true)
        second.began("a", at: start + 100)
        for step in 2...9 { _ = second.tick(at: start + Double(step) * 15, online: true) }
        #expect(second.tick(at: start + 150, online: true) == ["a"])

        // Counted per download: one of two ends, the clock stays; the
        // second ends, it goes; a byte afterwards lays no clock.
        second.ended("a")
        #expect(second.since["a"] != nil && second.watchesAny, "one of two downloads ended and the clock went")
        second.ended("a")
        #expect(second.since["a"] == nil && !second.watchesAny, "the last download ended and the clock stayed")
        second.heard("a", at: start + 160)
        #expect(second.since["a"] == nil, "a byte of a host without a download laid a clock")
        #expect(second.tick(at: start + 165, online: true).isEmpty, "no download, no clock")
    }

    // MARK: - At a host

    /// A host that answers every request the way `reply` decides.
    /// Unchecked because the listener and its connections are only touched
    /// on their queue after start.
    nonisolated final class Host: @unchecked Sendable {
        enum Reply: Sendable {
            case close
            case silent
            /// The head and the first bytes, then nothing, the connection held.
            case startThenSilent(head: String, body: Data)
            /// The head and the body, then close.
            case whole(head: String, body: Data)
            /// The head and the body but its last `tail` bytes, after `gap`
            /// seconds those, then close.
            case withTail(head: String, body: Data, tail: Int, gap: Double)
            /// Nothing by itself: the case sends on the connection (`handed`).
            case hand
        }
        private let listener: NWListener
        private let open = OpenConnections()
        private let reply: @Sendable (String) -> Reply
        let ranges = OSAllocatedUnfairLock<[String]>(initialState: [])
        /// When each request arrived, seconds after start.
        let arrivals = OSAllocatedUnfairLock<[Double]>(initialState: [])
        /// The connections a case answers itself, each with the path it asked
        /// for and how many pieces it got, in the order they asked.
        struct Handed {
            let path: String
            let connection: NWConnection
            var pieces = 0
        }
        let handed = OSAllocatedUnfairLock<[Handed]>(initialState: [])
        private let started = Date()
        private(set) var port: UInt16 = 0
        init(reply: @escaping @Sendable (String) -> Reply) throws {
            self.reply = reply
            listener = try LoopbackListener.make()
        }
        func start() async throws {
            listener.newConnectionHandler = { [reply, ranges, arrivals, handed, started, open] connection in
                open.hold(connection)
                connection.start(queue: .global())
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                    let head = String(decoding: data ?? Data(), as: UTF8.self)
                    let range = head.split(separator: "\r\n").first { $0.lowercased().hasPrefix("range:") }
                    ranges.withLock { $0.append(range.map(String.init) ?? "-") }
                    arrivals.withLock { $0.append(Date().timeIntervalSince(started)) }
                    switch reply(head) {
                    case .close:
                        connection.cancel()
                    case .silent:
                        break
                    case .hand:
                        let path = head.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                        handed.withLock { $0.append(Handed(path: path, connection: connection)) }
                    case .whole(let head, let body):
                        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in
                            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { connection.cancel() }
                        })
                    case .startThenSilent(let head, let body):
                        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in })
                    case .withTail(let head, let body, let tail, let gap):
                        let cut = body.count - tail
                        connection.send(content: Data(head.utf8) + body.subdata(in: 0..<cut), completion: .contentProcessed { _ in })
                        DispatchQueue.global().asyncAfter(deadline: .now() + gap) {
                            connection.send(content: body.subdata(in: cut..<body.count), completion: .contentProcessed { _ in
                                DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { connection.cancel() }
                            })
                        }
                    }
                }
            }
            port = try await withCheckedThrowingContinuation { continuation in
                let once = OSAllocatedUnfairLock(initialState: false)
                listener.stateUpdateHandler = { [listener] state in
                    if case .ready = state, once.withLock({ let was = $0; $0 = true; return !was }) {
                        continuation.resume(returning: listener.port?.rawValue ?? 0)
                    }
                }
                listener.start(queue: .global())
            }
        }
        func stop() {
            listener.cancel()
            open.end()
        }
        func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(port)/\(path)")! }
    }

    /// A downloader of the case's own: its own session, watch and settings,
    /// so no case ends, counts or waits for the downloads of another.
    private struct Own {
        let settings: OwnDefaults
        let downloader: FileDownloader

        init() {
            let settings = OwnDefaults()
            self.settings = settings
            downloader = FileDownloader(identifier: "own-\(UUID().uuidString)", defaults: settings.defaults)
        }

        func remove() {
            downloader.testEndSession()
            settings.remove()
        }

        func download(_ url: URL, onProgress: @escaping @Sendable (Double) -> Void = { _ in }) async -> Error? {
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent("silence-\(UUID().uuidString).mp3")
            defer { try? FileManager.default.removeItem(at: destination) }
            do {
                try await downloader.download(request: URLRequest(url: url), to: destination, onProgress: onProgress)
                return nil
            } catch {
                return error
            }
        }

        /// Moves the clock fifteen seconds after each look of the watch.
        func moves(_ clock: HandClock) async throws {
            var seen = downloader.testPasses
            while !Task.isCancelled {
                let now = downloader.testPasses
                if now > seen { clock.advance(15); seen = now }
                try await Task.sleep(for: .milliseconds(5))
            }
        }

        /// The download on a clock that moves fifteen seconds after each
        /// look of the watch, as the app's watch looks every fifteen. A
        /// watch that never ends it is ended with its session.
        func download(_ url: URL, on clock: HandClock) async -> Error? {
            let watched = downloader
            let cap = Task { try await Task.sleep(for: .seconds(20)); watched.testEndSession() }
            let mover = Task { try await moves(clock) }
            let error = await download(url)
            cap.cancel(); mover.cancel()
            return error
        }
    }

    /// One host after the other: both write the same line, and at the same
    /// time the line of one would stand for the other's.
    @Test("a host that closes or stays silent ends its downloads after the app's limit of two minutes, with one line",
          .serialized, arguments: [true, false])
    func aDeadHostEndsItsDownloads(closes: Bool) async throws {
        let own = Own()
        defer { own.remove() }
        let clock = HandClock()
        own.downloader.testSetClock(clock.date, tick: 0.02)
        let host = try Host { _ in closes ? .close : .silent }
        try await host.start()
        defer { host.stop() }
        let since = Date()
        let start = clock.now
        let error = await own.download(host.url("dead.mp3"), on: clock)
        #expect(error is SilentHostError, "it did not end as a silent host: \(String(describing: error))")
        #expect(clock.now.timeIntervalSince(start) >= 120, "it ended before the limit: \(clock.now.timeIntervalSince(start)) s")
        let lines = try AppLogLines.library(since: since, prefix: "DOWNLOAD silent")
        #expect(lines.contains { $0.contains("host=127.0.0.1") && $0.contains("seconds=120") }, "the line: \(lines)")
    }

    /// The watch may end a host between a download's entry and its count;
    /// the seam ends it right there. The download ends, and the watch
    /// counts nothing after it: a count without a download kept it looking.
    @Test("the watch ends a download right after its entry: afterwards it counts no download")
    func aDownloadEndedRightAfterItsEntryIsNotCounted() async throws {
        let host = try Host { _ in .silent }
        try await host.start()
        defer { host.stop() }
        let own = Own()
        defer { own.remove() }
        #expect(!own.downloader.testWatchesAny, "the precondition: no download counted")
        // Limits of its own: its line in the log never stands for that of the dead host.
        own.downloader.testSetSilence(limit: 2, tick: 0.25)
        own.downloader.testEndAfterEntry(true)
        let error = await own.download(host.url("entry.mp3"))
        #expect(error is SilentHostError, "the download did not end at its entry: \(String(describing: error))")
        #expect(!own.downloader.testWatchesAny, "the watch counts a download that does not run")
    }

    /// The host answers the first four that ask and leaves the others
    /// without a byte, as a queue behind them looks from the app. The clock
    /// moves only after a byte arrived, however late the system's session
    /// brings it. Should the session ask again by itself, that request is
    /// answered like the first one.
    @Test("eight downloads to a slow, answering host: none aborts, not even the waiting ones")
    func eightDownloadsAtASlowHostAllFinish() async throws {
        let (pieces, size) = (10, 65_536)
        let head = "HTTP/1.1 200 OK\r\nContent-Type: audio/mpeg\r\nContent-Length: \(pieces * size)\r\nConnection: close\r\n\r\n"
        let host = try Host { _ in .hand }
        try await host.start()
        defer { host.stop() }
        let own = Own()
        defer { own.remove() }
        let clock = HandClock()
        own.downloader.testSetClock(clock.date, tick: 0.02)
        let start = clock.now
        let heard = OSAllocatedUnfairLock(initialState: 0)
        let ended = OSAllocatedUnfairLock<[(any Error)?]>(initialState: [])
        for index in 0..<8 {
            let url = host.url("\(index).mp3")
            Task {
                let error = await own.download(url) { _ in heard.withLock { $0 += 1 } }
                ended.withLock { $0.append(error) }
            }
        }
        func anyEnded() -> Bool { ended.withLock { !$0.isEmpty } }
        func asked() -> [String] { host.handed.withLock { $0.map(\.path) } }
        /// Every connection of `paths`, or every one, has `count` pieces after this.
        func feed(_ count: Int, to paths: Set<String>? = nil) {
            let due = host.handed.withLock { all in
                all.indices.filter { paths?.contains(all[$0].path) != false && all[$0].pieces < count }.map { index in
                    defer { all[index].pieces = count }
                    return all[index]
                }
            }
            for one in due {
                let bytes = Data((one.pieces == 0 ? head : "").utf8) + Data(repeating: 0x41, count: (count - one.pieces) * size)
                one.connection.send(content: bytes, completion: .contentProcessed { _ in })
            }
        }
        let someAsked = await holds(within: Self.sessionLimit) { Set(asked()).count >= 4 }
        try #require(someAsked, "the precondition: four downloads asked the host")
        let answered = Set(asked().prefix(4))
        for piece in 1..<pieces {
            let (before, looks) = (heard.withLock { $0 }, own.downloader.testPasses)
            let arrived = await holds(within: Self.sessionLimit) {
                feed(piece, to: answered)
                return heard.withLock { $0 } > before || anyEnded()
            }
            try #require(!anyEnded(), "a download of the answering host ended at piece \(piece)")
            try #require(arrived, "no byte of piece \(piece) reached the app; asked: \(asked()) after \(host.arrivals.withLock { $0 }) s")
            clock.advance(15)
            let looked = await holds(within: Self.sessionLimit) { own.downloader.testPasses > looks + 1 || anyEnded() }
            try #require(!anyEnded(), "a download of the answering host ended after piece \(piece)")
            try #require(looked, "the watch no longer looks")
        }
        #expect(clock.now.timeIntervalSince(start) >= 120, "the precondition: the others waited past the limit without a byte")
        #expect(host.handed.withLock { all in all.allSatisfy { answered.contains($0.path) || $0.pieces == 0 } })
        let allEnded = await holds(within: Self.sessionLimit) {
            feed(pieces)
            return ended.withLock { $0.count } == 8
        }
        try #require(allEnded, "a download neither landed nor ended")
        let errors = ended.withLock { $0 }
        #expect(errors.allSatisfy { $0 == nil }, "a download of a living host ended: \(errors.compactMap { $0 })")
    }

    /// How long a case waits for the system's session, which a busy Mac can
    /// keep from its turn for more than a minute.
    private static let sessionLimit: Duration = .seconds(300)

    @Test("through the download path: a host falls silent in the middle of the track, the next attempt asks Range and the track is whole")
    func theNextAttemptContinuesWhereTheBytesStopped() async throws {
        let body = TrackFileSizeTests.audioBytes(100_000)
        let host = try Host { head in
            if head.lowercased().contains("range: bytes=") {
                return .whole(head: "HTTP/1.1 206 Partial Content\r\nContent-Type: audio/mpeg\r\nContent-Length: 50000\r\nContent-Range: bytes 50000-99999/100000\r\nETag: \"silence\"\r\nAccept-Ranges: bytes\r\nConnection: close\r\n\r\n",
                              body: body.subdata(in: 50_000..<100_000))
            }
            return .startThenSilent(head: "HTTP/1.1 200 OK\r\nContent-Type: audio/mpeg\r\nContent-Length: 100000\r\nETag: \"silence\"\r\nAccept-Ranges: bytes\r\nLast-Modified: Wed, 28 Oct 2026 10:00:00 GMT\r\n\r\n",
                                    body: body.subdata(in: 0..<50_000))
        }
        try await host.start()
        defer { host.stop() }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("silence-resume-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let itemId = "silence-\(UUID().uuidString)"
        let own = Own()
        defer { own.remove() }
        // The clock stands until the first half arrived, however late the
        // system's session brings it.
        let clock = HandClock()
        own.downloader.testSetClock(clock.date, tick: 0.02)
        let manager = DownloadManager(documents: directory,
                                      database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path),
                                      downloader: own.downloader)
        await manager.ensureScanned()
        let book = TrackFileSizeTests.book(itemId, path: host.url("track.mp3").absoluteString, size: 100_000)
        let provider = TrackFileSizeTests.SizedProvider(original: true)

        let silence = Task {
            let half = await holds(within: Self.sessionLimit) { (manager.phase[itemId]?.progress ?? 0) >= 0.5 }
            try #require(half, "the first half never arrived")
            try await own.moves(clock)
        }
        await manager.download(item: book, provider: provider, kind: nil)
        silence.cancel()
        let failed = if case .failed = manager.phase[itemId] { true } else { false }
        try #require(failed, "the silent host did not end as a failed download: \(String(describing: manager.phase[itemId]))")
        await manager.download(item: book, provider: provider, kind: nil)
        #expect(host.ranges.withLock { $0 }.last == "Range: bytes=50000-", "the next attempt began again: \(host.ranges.withLock { $0 })")
        let stored = try #require(manager.localTrackMap(forItemId: itemId)[0], "the track lies there")
        #expect(TrackFileSize.bytes(at: stored) == 100_000, "the stated size holds for the joined track")
    }
}
#endif
