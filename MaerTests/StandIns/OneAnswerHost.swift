// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Network
import os
@testable import Maer

/// A host that sends one fixed answer to every request and closes.
/// Unchecked because the listener and its connections are only touched
/// on the listener's own queue after start.
nonisolated final class OneAnswerHost: @unchecked Sendable {
    private let listener: NWListener
    private let taken = OpenConnections()
    private let answer: Data
    private(set) var port: UInt16 = 0

    init(head: String, body: Data) throws {
        answer = Data(head.utf8) + body
        listener = try LoopbackListener.make()
    }

    func start() async throws {
        listener.newConnectionHandler = { [answer, taken] connection in
            taken.hold(connection)
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { _, _, _, _ in
                connection.send(content: answer, completion: .contentProcessed { _ in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { connection.cancel() }
                })
            }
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
        taken.end()
    }
    var url: URL { URL(string: "http://127.0.0.1:\(port)/0.mp3")! }
}

/// What a stored track is made of: bytes, the head that states their
/// number, and a title that names one.
enum TrackSample {
    /// Bytes that read as an MPEG audio file to the download's sniffing.
    static func audioBytes(_ count: Int) -> Data {
        Data((0..<count).map { [0xFF, 0xFB, 0x90, 0x64][$0 % 4] })
    }

    static func withLength(_ length: Int) -> String {
        "HTTP/1.1 200 OK\r\nContent-Type: audio/mpeg\r\nContent-Length: \(length)\r\nConnection: close\r\n\r\n"
    }

    static func book(_ id: String, path: String, size: Int64, seconds: Double = 1) -> LibraryItemDetail {
        LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(metadata: nil, duration: seconds, chapters: nil, tracks: [
                ABSAudioTrack(index: 0, startOffset: 0, duration: seconds, contentUrl: path, metadata: ABSFileMetadata(size: size)),
            ]),
            userMediaProgress: nil)
    }
}
#endif
