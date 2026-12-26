// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
import UIKit
@testable import Maer

/// What the Jellyfin client sends, against a server of the test's own: one
/// sign-in for questions side by side, the password only to the server the
/// person typed, and long lists whole.
@Suite(.ownStores) @MainActor
struct JellyfinRequestTests {
    nonisolated private static let signInPath = "/Users/AuthenticateByName"

    private static func client(_ server: LoopbackServer, token: Secret? = nil) -> JellyfinClient {
        JellyfinClient(serverURL: server.url().absoluteString, username: "hoerer", password: "geheim-42",
                       deviceId: "device-request", accessToken: token, userId: token == nil ? nil : "u")
    }

    /// A server whose sign-in hands out a new token each time and ends the
    /// one before, as Jellyfin does for one device. A sign-in waits for the
    /// first gate, the refusal of the listing of the playlists for the
    /// second. A gate once open stays open.
    private static func rotatingServer(signIn: DispatchSemaphore? = nil, refusal: DispatchSemaphore? = nil) async throws -> LoopbackServer {
        let handedOut = Mutex(0)
        return try await LoopbackServer.start { request in
            if request.path == signInPath {
                pass(signIn)
                let number = handedOut.withLock { $0 += 1; return $0 }
                return .answer(.json(#"{"AccessToken": "t-\#(number)", "User": {"Id": "u"}}"#))
            }
            let current = handedOut.withLock { $0 }
            guard request.header("Authorization")?.contains(#"Token="t-\#(current)""#) == true else {
                if request.path == "/Users/u/Items" { pass(refusal) }
                return .answer(.status(401))
            }
            return .answer(.json(#"{"Items": []}"#))
        }
    }

    nonisolated private static func pass(_ gate: DispatchSemaphore?) {
        _ = gate?.wait(timeout: .now() + 20)
        gate?.signal()
    }

    private static func signIns(_ server: LoopbackServer) -> Int {
        server.requests.filter { $0.path == signInPath }.count
    }

    @Test("two questions without a token share one sign-in")
    func twoQuestionsShareOneSignIn() async throws {
        let gate = DispatchSemaphore(value: 0)
        let server = try await Self.rotatingServer(signIn: gate)
        defer { gate.signal(); server.stop() }
        let client = Self.client(server)
        let views = Task { try await client.views() }
        let lists = Task { try await client.playlists() }
        // Both stand at the sign-in by the time the first one arrives.
        await eventually("a sign-in is under way") { Self.signIns(server) > 0 }
        gate.signal()
        _ = try await (views.value, lists.value)
        #expect(Self.signIns(server) == 1, "each question signed in for itself and ended the other's token")
    }

    @Test("a refusal of the old token leaves the new one another question just got")
    func aLateRefusalKeepsTheNewToken() async throws {
        let gate = DispatchSemaphore(value: 0)
        let server = try await Self.rotatingServer(refusal: gate)
        defer { gate.signal(); server.stop() }
        let client = Self.client(server, token: "revoked")
        let lists = Task { try await client.playlists() }
        await eventually("the question with the old token is under way") { !server.requests.isEmpty }
        _ = try await client.views()
        #expect(Self.signIns(server) == 1, "the precondition: the other question has the new token")
        gate.signal()
        _ = try await lists.value
        #expect(Self.signIns(server) == 1, "the fresh token was thrown away with the refused one")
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

    @Test("a server that does not answer is said with the number the system reported")
    func silenceCarriesItsNumber() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        let client = Self.client(server)
        server.stop()
        let sentence = try #require(await client.testConnection())
        let numbers = [URLError.Code.cannotConnectToHost, .networkConnectionLost].map { "(\($0.rawValue))" }
        #expect(numbers.contains { sentence.hasSuffix($0) }, "\(sentence)")
    }

    @Test("the server's list of devices gets the version of this app and the kind of this device")
    func theHeaderNamesThisApp() async throws {
        let stand = try await JellyfinStand.start(["/Users/u/Views": #"{"Items": []}"#])
        defer { stand.stop() }
        _ = try await stand.client.views()
        let version = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let header = try #require(stand.server.requests.first?.header("Authorization"))
        #expect(header.contains(#"Version="\#(version)""#), "\(header)")
        #expect(header.contains(#"Device="\#(UIDevice.current.model)""#), "\(header)")
    }

    @Test("a library of more albums than one page holds comes whole")
    func theAlbumListComesWhole() async throws {
        let server = try await LoopbackServer.start { request in
            let start = Int(request.query("StartIndex") ?? "") ?? 0
            let limit = Int(request.query("Limit") ?? "") ?? 0
            let items = (start..<max(start, min(620, start + limit))).map { #"{"Id": "a\#($0)", "Name": "Album \#($0)"}"# }
            return .answer(.json(#"{"Items": [\#(items.joined(separator: ","))]}"#))
        }
        defer { server.stop() }
        let provider = JellyfinProvider(client: Self.client(server, token: "token-1"))
        #expect(try await provider.fetchLibraryItems(libraryId: provider.providerId).count == 620)
    }

    @Test("a long list goes to a playlist and out of it in addresses a server takes, each song once and in order")
    func aLongListGoesInParts() async throws {
        let songs = (0..<250).map { "song-\($0)" }
        let jf = try await JellyfinStand.start()
        defer { jf.stop() }
        try await jf.client.addToPlaylist(playlistId: "p", songIds: songs)
        let added = jf.server.requests.compactMap { $0.query("Ids") }
        #expect(added.count == 3, "\(added.count) requests")
        #expect(added.flatMap { $0.split(separator: ",").map(String.init) } == songs)
        try await jf.client.removeFromPlaylist(playlistId: "p", entryIds: songs)
        #expect(jf.server.requests.compactMap { $0.query("EntryIds") }.flatMap { $0.split(separator: ",").map(String.init) } == songs)

        let sub = try await SubsonicStand.start()
        defer { sub.stop() }
        try await sub.provider.addSongs(songs, toPlaylistItemId: "sub:playlist:p")
        let parts = sub.asked("updatePlaylist").map { request in
            (URLComponents(string: request.target)?.queryItems ?? []).filter { $0.name == "songIdToAdd" }.compactMap(\.value)
        }
        #expect(parts.count == 3, "\(parts.count) requests")
        #expect(parts.flatMap { $0 } == songs)
    }

    /// Jellyfin leaves the number of songs out unless it is asked for.
    @Test("the playlists are asked with the number of their songs")
    func thePlaylistsComeWithTheirNumber() async throws {
        let server = try await LoopbackServer.start { request in
            let count = request.query("Fields")?.contains("ChildCount") == true ? #", "ChildCount": 7"# : ""
            return .answer(.json(#"{"Items": [{"Id": "p", "Name": "P"\#(count)}]}"#))
        }
        defer { server.stop() }
        let provider = JellyfinProvider(client: Self.client(server, token: "token-1"))
        #expect(try await provider.allPlaylists().map(\.songCount) == [7])
    }
}
#endif
