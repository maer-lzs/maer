// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// A Subsonic server of a test's own on the loopback, with the app's own
/// client and provider before it. Every endpoint answers the inner part a
/// test gives it, an endpoint without one answers an empty success, one a
/// test refuses answers an error of the protocol, 70 by itself, and one it blocks answers
/// 403 as a door before the server does.
@MainActor
struct SubsonicStand {
    private final class Book: Sendable {
        let answers = Mutex<[String: String]>([:])
        let refused = Mutex<[String: Int]>([:])
        let blocked = Mutex<Set<String>>([])
    }

    let server: LoopbackServer
    let client: SubsonicClient
    let provider: SubsonicProvider
    private let book: Book

    static func start(_ answers: [String: String] = [:], plays: HeldPlays = HeldPlays(database: nil)) async throws -> SubsonicStand {
        let book = Book()
        book.answers.withLock { $0 = answers }
        let server = try await LoopbackServer.start { request in
            let endpoint = Self.endpoint(request)
            if book.blocked.withLock({ $0.contains(endpoint) }) { return .answer(.status(403)) }
            if let code = book.refused.withLock({ $0[endpoint] }) {
                return .answer(.json(#"{"subsonic-response": {"status": "failed", "version": "1.16.1", "error": {"code": \#(code), "message": "refused"}}}"#))
            }
            let inner = book.answers.withLock { $0[endpoint] }.map { ", " + $0 } ?? ""
            return .answer(.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1"\#(inner)}}"#))
        }
        let client = try #require(SubsonicClient(serverURL: server.url().absoluteString, username: "hoerer", password: "geheim-42"))
        return SubsonicStand(server: server, client: client, provider: SubsonicProvider(client: client, plays: plays), book: book)
    }

    /// `getAlbum` of `/rest/getAlbum.view`.
    nonisolated static func endpoint(_ request: LoopbackServer.Request) -> String {
        (request.path.split(separator: "/").last.map(String.init) ?? "").replacingOccurrences(of: ".view", with: "")
    }

    func answer(_ endpoint: String, _ inner: String) { book.answers.withLock { $0[endpoint] = inner } }
    func refuse(_ endpoint: String, _ on: Bool = true, code: Int = 70) {
        book.refused.withLock { $0[endpoint] = on ? code : nil }
    }

    func block(_ endpoint: String, _ on: Bool = true) {
        book.blocked.withLock { blocked in
            if on { _ = blocked.insert(endpoint) } else { _ = blocked.remove(endpoint) }
        }
    }

    /// The requests of one endpoint, in their order.
    func asked(_ endpoint: String) -> [LoopbackServer.Request] {
        server.requests.filter { Self.endpoint($0) == endpoint }
    }

    func stop() { server.stop() }
}

/// A Jellyfin server of a test's own on the loopback, signed in as the user
/// `u`. A path answers the JSON a test gives it, `path?ParentId=x` before
/// the bare path; a path without one answers 404, a write 204, and a path a
/// test blocks 403.
@MainActor
struct JellyfinStand {
    private final class Book: Sendable {
        let answers = Mutex<[String: String]>([:])
        let blocked = Mutex<Set<String>>([])
    }

    let server: LoopbackServer
    let client: JellyfinClient
    let provider: JellyfinProvider
    private let book: Book

    static func start(_ answers: [String: String] = [:], plays: HeldPlays = HeldPlays(database: nil)) async throws -> JellyfinStand {
        let book = Book()
        book.answers.withLock { $0 = answers }
        let server = try await LoopbackServer.start { request in
            if book.blocked.withLock({ $0.contains(request.path) }) { return .answer(.status(403)) }
            guard request.method == "GET" else { return .answer(.status(204)) }
            let answer = book.answers.withLock { answers in
                request.query("ParentId").flatMap { answers["\(request.path)?ParentId=\($0)"] } ?? answers[request.path]
            }
            guard let answer else { return .answer(.status(404)) }
            return .answer(.json(answer))
        }
        let client = JellyfinClient(serverURL: server.url().absoluteString, username: "hoerer", password: nil,
                                    deviceId: "device-stand", accessToken: "token-1", userId: "u")
        return JellyfinStand(server: server, client: client, provider: JellyfinProvider(client: client, plays: plays), book: book)
    }

    func answer(_ path: String, _ json: String) { book.answers.withLock { $0[path] = json } }
    func block(_ path: String, _ on: Bool = true) {
        book.blocked.withLock { blocked in
            if on { _ = blocked.insert(path) } else { _ = blocked.remove(path) }
        }
    }

    /// The positions that were sent since `from` requests, taken or refused:
    /// the file, its seconds and whether it counts as played.
    func written(since from: Int = 0) -> [(id: String, seconds: Double, played: Bool)] {
        server.requests.dropFirst(from).compactMap { request in
            let parts = request.path.split(separator: "/").map(String.init)
            guard request.method == "POST", parts.count == 3, parts[0] == "UserItems", parts[2] == "UserData",
                  let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
                  let ticks = body["PlaybackPositionTicks"] as? Double, let played = body["Played"] as? Bool else { return nil }
            return (parts[1], ticks / 10_000_000, played)
        }
    }

    func stop() { server.stop() }
}
#endif
