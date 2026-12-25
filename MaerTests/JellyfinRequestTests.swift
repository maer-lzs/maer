// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What the Jellyfin client sends, against a server of the test's own: the
/// password goes only to the server the person typed.
@Suite(.ownStores) @MainActor
struct JellyfinRequestTests {
    nonisolated private static let signInPath = "/Users/AuthenticateByName"

    private static func client(_ server: LoopbackServer) -> JellyfinClient {
        JellyfinClient(serverURL: server.url().absoluteString, username: "hoerer", password: "geheim-42",
                       deviceId: "device-request", accessToken: nil, userId: nil)
    }

    /// `127.0.0.1` is the server, `localhost` a foreign host at the same port.
    @Test("a redirect to another host gets no password, one on the same host is followed")
    func thePasswordStaysWithItsServer() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        defer { server.stop() }
        let signedIn = LoopbackServer.Answer.json(#"{"AccessToken": "t", "User": {"Id": "u"}}"#)
        let foreign = server.url(Self.signInPath, host: "localhost").absoluteString
        server.reply { request in
            request.header("Host")?.hasPrefix("localhost") == true ? .answer(signedIn) : .answer(.redirect(to: foreign, status: 307))
        }
        #expect(await Self.client(server).testConnection() != nil, "a sign-in at a foreign host counts as one here")
        #expect(!server.requests.contains { $0.header("Host")?.hasPrefix("localhost") == true }, "the password went to a foreign host")

        let moved = server.url("/jellyfin" + Self.signInPath).absoluteString
        server.reply { request in
            request.path == Self.signInPath ? .answer(.redirect(to: moved, status: 307)) : .answer(signedIn)
        }
        #expect(await Self.client(server).testConnection() == nil, "a redirect on the server itself no longer signs in")
        let body = String(decoding: server.requests.last?.body ?? Data(), as: UTF8.self)
        #expect(body.contains("geheim-42"))
    }

    /// The secret of Quick Connect rides in the address of the look and in
    /// the body of the sign-in.
    @Test("a redirect to another host gets no secret of Quick Connect, at the look and at the sign-in")
    func theSecretStaysWithItsServer() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        defer { server.stop() }
        let foreign = server.url("/elsewhere", host: "localhost").absoluteString
        server.reply { request in
            request.path == "/elsewhere" ? .answer(.json("{}")) : .answer(.redirect(to: foreign + "?" + (request.query("secret") ?? ""), status: 307))
        }
        _ = await Self.client(server).quickConnectAnswer(secret: "quick-7")
        _ = try? await Self.client(server).signIn(quickConnectSecret: "quick-7")
        #expect(server.requests.count >= 2, "the precondition: both were asked")
        #expect(!server.requests.contains { $0.path == "/elsewhere" }, "the secret went to a foreign host")
    }
}
#endif
