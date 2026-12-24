// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Network
import Synchronization
import os

/// The one server of the tests: real HTTP over 127.0.0.1, so the app's own
/// sessions, redirects and players talk to it as to any server. A test says
/// what it answers, reads what it was asked, and stops it at the end:
///
///     let server = try await LoopbackServer.start { request in
///         request.path == "/login" ? .answer(.json(#"{"ok": true}"#)) : .answer(.status(404))
///     }
///     defer { server.stop() }
///
/// It reads each request whole, body included, before it answers, and takes
/// one request per connection (`Connection: close`).
nonisolated final class LoopbackServer: Sendable {
    struct Request: Sendable {
        let method: String
        /// Path and query as they were sent.
        let target: String
        let headers: [(name: String, value: String)]
        let body: Data

        var path: String { target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? target }

        /// The value of a query item; nil when the address has none.
        func query(_ name: String) -> String? {
            URLComponents(string: target)?.queryItems?.first { $0.name == name }?.value
        }

        /// Every value of a header, blind to case: a header sent twice shows twice.
        func values(_ name: String) -> [String] {
            headers.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }.map(\.value)
        }

        func header(_ name: String) -> String? { values(name).first }
    }

    struct Answer: Sendable {
        var status = 200
        var headers: [(name: String, value: String)] = []
        var body = Data()
        /// Sent in steps of so many bytes with so much time between them;
        /// nil sends it whole.
        var pace: (bytes: Int, every: Duration)?
        /// The time before the head goes out.
        var delay: Duration = .zero
        /// Whether a `Range` is honoured with 206, as file servers do.
        var takesRanges = false
        /// Closes the connection after so many bytes of the body, though the
        /// head announced all of them.
        var breaksAfter: Int?

        static func status(_ status: Int, headers: [(name: String, value: String)] = []) -> Answer {
            Answer(status: status, headers: headers)
        }
        static func json(_ text: String, status: Int = 200) -> Answer {
            Answer(status: status, headers: [("Content-Type", "application/json")], body: Data(text.utf8))
        }
        static func file(_ body: Data, type: String) -> Answer {
            Answer(headers: [("Content-Type", type), ("Accept-Ranges", "bytes")], body: body, takesRanges: true)
        }
        static func redirect(to url: String, status: Int = 302) -> Answer {
            Answer(status: status, headers: [("Location", url)])
        }
    }

    enum Reply: Sendable {
        case answer(Answer)
        /// Takes the request and never answers; the connection stays open
        /// until the client gives it up (`unanswered`).
        case silence
        /// Closes the connection without an answer.
        case hangUp
    }

    private struct State {
        var port: UInt16 = 0
        var requests: [Request] = []
        var unanswered: [ObjectIdentifier: Request] = [:]
        var reply: @Sendable (Request) -> Reply
    }

    private let listener: NWListener
    private let state: Mutex<State>
    /// Every connection under way, ended at `stop()`, also one that arrives
    /// while it stops.
    private let open = OpenConnections()

    private init(listener: NWListener, reply: @escaping @Sendable (Request) -> Reply) {
        self.listener = listener
        state = Mutex(State(reply: reply))
    }

    /// A server that listens when this returns.
    static func start(_ reply: @escaping @Sendable (Request) -> Reply) async throws -> LoopbackServer {
        let server = LoopbackServer(listener: try LoopbackListener.make(), reply: reply)
        try await server.listen()
        return server
    }

    /// What it was asked so far, in the order the requests were complete.
    var requests: [Request] { state.withLock { $0.requests } }

    /// The requests taken in silence whose client still waits.
    var unanswered: [Request] { state.withLock { Array($0.unanswered.values) } }

    var port: UInt16 { state.withLock { $0.port } }

    /// The address of a path here. `localhost` is a second host at the same
    /// port, for a test about foreign hosts.
    func url(_ path: String = "", host: String = "127.0.0.1") -> URL {
        URL(string: "http://\(host):\(port)\(path)")!
    }

    /// From now on it answers so.
    func reply(_ reply: @escaping @Sendable (Request) -> Reply) { state.withLock { $0.reply = reply } }

    /// Ends every connection under way, as a server that goes down does; the
    /// port stays its own, so no other process answers in its place.
    func dropConnections() {
        state.withLock { $0.unanswered = [:] }
        open.drop()
    }

    func stop() {
        listener.cancel()
        state.withLock { $0.unanswered = [:] }
        open.end()
    }

    private func listen() async throws {
        listener.newConnectionHandler = { [self] connection in
            open.hold(connection)
            connection.start(queue: DispatchQueue(label: "loopback-server"))
            receive(connection, Data())
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            // The listener reports several states; the first that settles it counts.
            let waiting = OSAllocatedUnfairLock<CheckedContinuation<Void, any Error>?>(initialState: continuation)
            let settle: @Sendable (Result<Void, any Error>) -> Void = { result in
                let held = waiting.withLock { waiting in
                    defer { waiting = nil }
                    return waiting
                }
                held?.resume(with: result)
            }
            listener.stateUpdateHandler = { [self] now in
                switch now {
                case .ready:
                    state.withLock { $0.port = listener.port?.rawValue ?? 0 }
                    settle(.success(()))
                case .failed(let error): settle(.failure(error))
                case .cancelled:
                    settle(.failure(CancellationError()))
                    // The handlers hold this server; without them it can go.
                    // Taken away before, a connection on its way would be
                    // nobody's and stand open for good.
                    listener.newConnectionHandler = nil
                    listener.stateUpdateHandler = nil
                default: break
                }
            }
            listener.start(queue: DispatchQueue(label: "loopback-listener"))
        }
    }

    private func end(_ connection: NWConnection) {
        state.withLock { $0.unanswered[ObjectIdentifier(connection)] = nil }
        open.release(connection)
        connection.cancel()
    }

    private func receive(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, done, error in
            let buffer = before + (data ?? Data())
            // A TLS greeting begins with 0x16: this server speaks plain HTTP
            // and would wait for a head that never comes.
            if buffer.first == 0x16 { return end(connection) }
            if let request = Self.parse(buffer) {
                let reply = state.withLock { state in
                    state.requests.append(request)
                    return state.reply
                }
                switch reply(request) {
                case .answer(let answer): send(answer, to: request, over: connection)
                case .silence:
                    state.withLock { $0.unanswered[ObjectIdentifier(connection)] = request }
                    untilGivenUp(connection)
                case .hangUp: end(connection)
                }
            } else if done || error != nil {
                end(connection)
            } else {
                receive(connection, buffer)
            }
        }
    }

    /// Reads on without a use for it: a client that closes its side ends the read.
    private func untilGivenUp(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] _, _, done, error in
            if done || error != nil { end(connection) } else { untilGivenUp(connection) }
        }
    }

    /// The request in what has arrived; nil while its head or body is not complete.
    static func parse(_ data: Data) -> Request? {
        guard let gap = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<gap.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        guard start.count >= 2 else { return nil }
        let headers = lines.dropFirst().compactMap { line -> (name: String, value: String)? in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            return (String(line[..<colon]), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
        let length = headers.first { $0.name.lowercased() == "content-length" }.flatMap { Int($0.value) } ?? 0
        let body = data[gap.upperBound...]
        guard body.count >= length else { return nil }
        return Request(method: String(start[0]), target: String(start[1]), headers: headers, body: Data(body.prefix(length)))
    }

    /// The bytes a `Range: bytes=a-b` asks for, clamped to the body; nil for
    /// a range that begins behind its end.
    static func range(_ header: String, count: Int) -> Range<Int>? {
        guard header.hasPrefix("bytes=") else { return 0..<count }
        let bounds = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard bounds.count == 2 else { return 0..<count }
        // `-n` asks for the last n bytes.
        guard let from = bounds[0] else { return max(0, count - (bounds[1] ?? 0))..<count }
        let to = min(bounds[1] ?? count - 1, count - 1)
        return from <= to ? from..<(to + 1) : nil
    }

    /// Status, headers and the bytes to send for a request.
    static func resolved(_ answer: Answer, for request: Request) -> (head: Data, body: Data) {
        var status = answer.status
        var headers = answer.headers
        var body = answer.body
        if answer.takesRanges, status == 200, let asked = request.header("Range") {
            if let part = Self.range(asked, count: body.count) {
                status = 206
                headers.append(("Content-Range", "bytes \(part.lowerBound)-\(part.upperBound - 1)/\(body.count)"))
                body = body.subdata(in: part)
            } else {
                status = 416
                headers.append(("Content-Range", "bytes */\(body.count)"))
                body = Data()
            }
        }
        // These carry no body and no length.
        let isBare = status == 204 || status == 304
        if !isBare, !headers.contains(where: { $0.name.lowercased() == "content-length" }) {
            headers.append(("Content-Length", "\(body.count)"))
        }
        headers.append(("Connection", "close"))
        let head = "HTTP/1.1 \(status) Answer\r\n"
            + headers.map { "\($0.name): \($0.value)\r\n" }.joined() + "\r\n"
        return (Data(head.utf8), isBare || request.method == "HEAD" ? Data() : body)
    }

    private func send(_ answer: Answer, to request: Request, over connection: NWConnection) {
        let (head, whole) = Self.resolved(answer, for: request)
        let body = answer.breaksAfter.map { whole.prefix($0) } ?? whole
        let breaks = body.count < whole.count
        guard let pace = answer.pace, !body.isEmpty else {
            return later(answer.delay, connection) { [self] in send([head + body], every: .zero, breaks: breaks, over: connection) }
        }
        let steps = stride(from: 0, to: body.count, by: max(1, pace.bytes)).map { Data(body.dropFirst($0).prefix(pace.bytes)) }
        later(answer.delay, connection) { [self] in send([head] + steps, every: pace.every, breaks: breaks, over: connection) }
    }

    /// Sends the pieces one after the other. The last one closes the sending
    /// side, so the client has every byte before the connection ends. All
    /// pieces belong to that one final message: a piece of another message
    /// would wait for the end of the one before, which never comes.
    private func send(_ pieces: [Data], every gap: Duration, breaks: Bool, over connection: NWConnection) {
        guard let piece = pieces.first else { return end(connection) }
        let isLast = pieces.count == 1
        connection.send(content: piece, contentContext: breaks ? .defaultMessage : .finalMessage,
                        isComplete: isLast && !breaks, completion: .contentProcessed { [self] error in
            guard error == nil, !isLast else { return end(connection) }
            later(gap, connection) { [self] in send(Array(pieces.dropFirst()), every: gap, breaks: breaks, over: connection) }
        })
    }

    private func later(_ delay: Duration, _ connection: NWConnection, _ work: @escaping @Sendable () -> Void) {
        guard delay > .zero else { return work() }
        let seconds = Double(delay.components.seconds) + Double(delay.components.attoseconds) / 1e18
        (connection.queue ?? .global()).asyncAfter(deadline: .now() + seconds, execute: work)
    }
}
#endif
