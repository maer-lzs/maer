// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Network
import Testing
import os

/// A host that records the head of every request and answers by path:
/// `/start` redirects to `location`, anything else gets a short body.
/// Unchecked because the listener and its connections are only touched
/// on the listener's own queue after start; the heads sit behind a lock.
nonisolated final class HeadRecordingHost: @unchecked Sendable {
    private let listener: NWListener
    private let open = OpenConnections()
    private let heads = OSAllocatedUnfairLock(initialState: [String]())
    private let lapsed = OSAllocatedUnfairLock(initialState: false)
    private let lapsedCount = OSAllocatedUnfairLock(initialState: 0)
    private let location = OSAllocatedUnfairLock(initialState: "")
    private let status = OSAllocatedUnfairLock(initialState: "302 Found")
    /// The paths that redirect; every other path gets the body.
    let redirecting = OSAllocatedUnfairLock(initialState: "/start")
    private let body: Data
    private let contentType: String
    private(set) var port: UInt16 = 0

    /// Seconds every answer waits before it is sent.
    private let delay: Double
    /// How fast an answer is sent; nil sends it at once.
    private let bytesPerSecond: Int?

    init(body: Data, contentType: String, delay: Double = 0, bytesPerSecond: Int? = nil) throws {
        self.body = body
        self.contentType = contentType
        self.delay = delay
        self.bytesPerSecond = bytesPerSecond
        listener = try LoopbackListener.make()
    }

    func redirect(to url: URL, status code: Int = 302) {
        location.withLock { $0 = url.absoluteString }
        let reason = [301: "Moved Permanently", 302: "Found", 307: "Temporary Redirect", 308: "Permanent Redirect"][code] ?? "Found"
        status.withLock { $0 = "\(code) \(reason)" }
    }

    /// Every recorded head, lowercased.
    var recorded: [String] { heads.withLock { $0 } }

    func start() async throws {
        listener.newConnectionHandler = { [self] connection in serve(connection) }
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
        open.end()
    }

    /// The host stops answering but keeps its port: every connection
    /// after this is closed at once without an answer and counted, so
    /// no other process can take the port and answer in its place.
    func lapse() { lapsed.withLock { $0 = true } }

    /// The connections closed without an answer since `lapse()`.
    var lapsedConnections: Int { lapsedCount.withLock { $0 } }

    /// The byte range a head asks for (`Range: bytes=a-b` or `bytes=a-`),
    /// clamped to the body; nil without one.
    nonisolated static func range(in head: String, count: Int) -> ClosedRange<Int>? {
        guard count > 0,
              let line = head.split(separator: "\r\n").first(where: { $0.lowercased().hasPrefix("range: bytes=") }) else { return nil }
        let bounds = line.dropFirst("range: bytes=".count).split(separator: "-", omittingEmptySubsequences: false)
        guard let start = bounds.first.flatMap({ Int($0) }), start < count else { return nil }
        let end = bounds.count > 1 ? Int(bounds[1]) ?? (count - 1) : count - 1
        return start...min(end, count - 1)
    }

    private func serve(_ connection: NWConnection) {
        if lapsed.withLock({ $0 }) {
            lapsedCount.withLock { $0 += 1 }
            connection.cancel()
            return
        }
        open.hold(connection)
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [self] data, _, _, _ in
            let head = String(decoding: data ?? Data(), as: UTF8.self)
            heads.withLock { $0.append(head.lowercased()) }
            let path = head.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            let answer: Data
            if path.hasPrefix(redirecting.withLock { $0 }) {
                let target = location.withLock { $0 }
                let line = status.withLock { $0 }
                answer = Data("HTTP/1.1 \(line)\r\nLocation: \(target)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
            } else if let range = Self.range(in: head, count: body.count) {
                // A stream asset asks in ranges and fails an answer without them.
                let part = body.subdata(in: range.lowerBound..<(range.upperBound + 1))
                answer = Data("HTTP/1.1 206 Partial Content\r\nContent-Type: \(contentType)\r\nContent-Range: bytes \(range.lowerBound)-\(range.upperBound)/\(body.count)\r\nContent-Length: \(part.count)\r\nAccept-Ranges: bytes\r\nConnection: close\r\n\r\n".utf8) + part
            } else {
                answer = Data("HTTP/1.1 200 OK\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nAccept-Ranges: bytes\r\nConnection: close\r\n\r\n".utf8) + body
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
                send(answer, from: 0, on: connection)
            }
        }
    }

    private func send(_ answer: Data, from start: Int, on connection: NWConnection) {
        let end = min(answer.count, start + (bytesPerSecond.map { max($0 / 10, 1) } ?? answer.count))
        connection.send(content: answer.subdata(in: start..<end), completion: .contentProcessed { [self] error in
            if error == nil, end < answer.count {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { [self] in send(answer, from: end, on: connection) }
            } else {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { connection.cancel() }
            }
        })
    }
}

/// The body a recording host serves where the asker reads sound.
enum ShortSound {
    /// A short CAF tone, so the stream asset has something it can read.
    static func tone(seconds: Int = 1) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("h0-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(8_000 * seconds)))
        buffer.frameLength = buffer.frameCapacity
        try file.write(from: buffer)
        return try Data(contentsOf: url)
    }
}
#endif
