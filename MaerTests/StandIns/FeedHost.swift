// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Network
import Testing
import os
@testable import Maer

/// A plain-HTTP stand on the loopback: silent, 503, or a body that
/// trickles in a byte at a time. Unchecked, because `port` is written
/// once in `start` before anyone reads it; everything else is a `let`
/// or behind the lock.
///
/// An attempt is counted when its CONNECTION is accepted, not when its
/// bytes are read: the read completes on another queue and, under load,
/// after the client already gave up, so a count read at once raced it.
/// Unchecked because the count sits behind a lock and the listener and
/// its mode are set once.
nonisolated final class FeedHost: @unchecked Sendable {
    enum Mode: Sendable {
        case silent, unavailable, trickle(bytes: Int, gapMs: Int)
        /// One whole answer: the status and the body, at once.
        case answer(status: Int, body: Data)
    }
    private let listener: NWListener
    private let open = OpenConnections()
    private let mode: Mode
    private let attempts = OSAllocatedUnfairLock(initialState: 0)
    private(set) var port: UInt16 = 0
    var requestCount: Int { attempts.withLock { $0 } }

    /// The count once it has reached `expected` (or three seconds have
    /// passed), after a short grace in which a surplus attempt would still
    /// show. So "exactly one" stays a claim about one, not about timing.
    func settledCount(expected: Int) async -> Int {
        let deadline = ContinuousClock.now + .seconds(3)
        while requestCount < expected, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        // A negative window with its reason: nothing marks
        // that a further request will not come. Here the client's fetch
        // has ended, so the grace only lets a request already sent reach
        // the stand; the cover witnesses ask with `expected: 0` for a
        // fetch that must not happen at all, and wait the same window.
        try? await Task.sleep(for: .milliseconds(300))
        return requestCount
    }

    private init(mode: Mode) throws {
        self.mode = mode
        listener = try LoopbackListener.make()
    }

    static func start(_ mode: Mode) async throws -> FeedHost {
        let stand = try FeedHost(mode: mode)
        stand.listener.newConnectionHandler = { [stand] connection in stand.serve(connection) }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let once = OSAllocatedUnfairLock(initialState: false)
            stand.listener.stateUpdateHandler = { [stand] state in
                let first = once.withLock { done in
                    let was = done
                    if case .ready = state { done = true } else if case .failed = state { done = true }
                    return !was && done
                }
                if first, case .ready = state { continuation.resume(returning: stand.listener.port?.rawValue ?? 0) }
                if first, case .failed(let error) = state { continuation.resume(throwing: error) }
            }
            stand.listener.start(queue: .global())
        }
        stand.port = port
        return stand
    }

    func stop() {
        listener.cancel()
        open.end()
    }

    private func serve(_ connection: NWConnection) {
        attempts.withLock { $0 += 1 }
        open.hold(connection)
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [self] _, _, _, _ in
            switch mode {
            case .silent:
                break
            case .unavailable:
                let head = "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in connection.cancel() })
            case .answer(let status, let body):
                let head = "HTTP/1.1 \(status) Answer\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            case .trickle(let bytes, let gapMs):
                let head = "HTTP/1.1 200 OK\r\nContent-Length: \(bytes)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
                for index in 0..<bytes {
                    DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(gapMs * (index + 1))) {
                        connection.send(content: Data("x".utf8), completion: .contentProcessed { _ in
                            if index == bytes - 1 { connection.cancel() }
                        })
                    }
                }
            }
        }
    }
}

/// Shows and subscriptions of a witness's own, for what asks a feed host.
@MainActor
enum OwnSubscriptions {
    static func show(_ url: URL, title: String, episodes: Int = 2) -> PodcastShow {
        PodcastShow(id: PodcastIdentity.feedKey(url.absoluteString), title: title,
                    author: nil, artworkURL: nil, description: nil,
                    feedURL: url.absoluteString,
                    episodes: (0..<episodes).map {
                        PodcastEpisode(guid: "rss:bulk:\(url.host ?? "-")-\($0)", title: "\(title) \($0)",
                                       audioURL: "https://\(url.host ?? "x")/\($0).mp3",
                                       pubDate: Double($0 + 1), duration: 60)
                    })
    }

    /// A store of its own, on its own files and suite.
    static func store() async throws -> (PodcastSubscriptions, () -> Void) {
        let (subs, _, cleanup) = try await storeAndDefaults()
        return (subs, cleanup)
    }

    /// The same store with its suite: the states and marks it writes land
    /// there, not in the app's domain, so a witness reads them there.
    static func storeAndDefaults() async throws -> (PodcastSubscriptions, UserDefaults, () -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bulk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "bulk-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let subs = PodcastSubscriptions(
            fileURL: folder.appendingPathComponent("podcast_subscriptions.json"),
            database: MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path),
            defaults: defaults, isTheApp: false)
        await subs.ensureLoaded()
        // The server's shows count as read, whatever the host's switch says;
        // a witness of the unread server sets its own.
        subs.serverShowsRead = { true }
        subs.serverShowsWhole = { true }
        return (subs, defaults, {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        })
    }
}
#endif
