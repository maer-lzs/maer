// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Where a song of a Jellyfin server ends is asked with HEAD, before a
/// stream and before a download: the server converts some files, and every
/// GET, also one for a single byte, begins a conversion of its own.
@Suite(.ownStores) @MainActor
struct JellyfinHeadTests {
    nonisolated private static let song = "/music/Audio/s1/universal"
    nonisolated private static let sound = Data(repeating: 7, count: 4096)

    /// The two ways that ask for the end: a stream with a sign-in, and a
    /// download from a server with headers of its own.
    nonisolated enum Way: String, CaseIterable, Sendable { case stream, download }

    /// How the server gives the file: converted while it sends, whatever the
    /// range, or as it lies there.
    nonisolated enum Delivery: String, CaseIterable, Sendable {
        case converted, direct

        var answer: LoopbackServer.Answer {
            switch self {
            case .converted: LoopbackServer.Answer(headers: [("Content-Type", "audio/mpeg"), ("Accept-Ranges", "none")], body: JellyfinHeadTests.sound)
            case .direct: .file(JellyfinHeadTests.sound, type: "audio/mpeg")
            }
        }
    }

    private static func client(of server: LoopbackServer) -> JellyfinClient {
        JellyfinClient(serverURL: server.url("/music").absoluteString, username: "hoerer", password: nil,
                       deviceId: "device-head", accessToken: Secret("head-token"), userId: "u")
    }

    private static func asked(_ server: LoopbackServer) -> [String] {
        server.requests.map { "\($0.method) \($0.path)" }
    }

    /// The plan of the song's stream, as the player makes it.
    private static func plan(at server: LoopbackServer) async throws -> ServerHeaders.Stream {
        let client = Self.client(of: server)
        let signIn: @Sendable (URL) async -> [String: String]? = { address in
            await client.streamAuthorization(for: address).map { ["Authorization": $0] } ?? [:]
        }
        let url = try #require(client.streamURL(songId: "s1"))
        let headers = try #require(await signIn(url))
        try #require(url.path == song && !headers.isEmpty, "the precondition: the song is asked with the sign-in")
        return await ServerHeaders.$witness.withValue(MemoryHeaderKeys().keys()) {
            await SignInStream.plan(for: url, sourceHeaders: headers, signIn: signIn)
        }
    }

    /// The bytes a download of the song keeps.
    private static func download(from server: LoopbackServer) async throws -> Data {
        let folder = try OwnFolder(), own = OwnDefaults()
        let downloader = FileDownloader(identifier: "own-\(UUID().uuidString)", defaults: own.defaults)
        defer { downloader.testEndSession(); own.remove(); folder.remove() }
        let request = URLRequest(url: try #require(Self.client(of: server).streamURL(songId: "s1")))
        let target = folder.file("s1.mp3")
        try await ServerHeaders.$witness.withValue(GateHeader.headers(port: Int(server.port)).keys()) {
            try await downloader.download(request: request, to: target, onProgress: { _ in })
        }
        return try Data(contentsOf: target)
    }

    @Test("the question for the end begins no conversion and reads no byte", arguments: Delivery.allCases, Way.allCases)
    func theEndIsAskedWithHead(delivery: Delivery, way: Way) async throws {
        let server = try await LoopbackServer.start { _ in .answer(delivery.answer) }
        defer { server.stop() }
        switch way {
        case .stream:
            let plan = try await Self.plan(at: server)
            guard case .resolved(let end, let headers) = plan else {
                Issue.record("the stream was not planned: \(plan)"); return
            }
            #expect(end.path == Self.song && headers["Authorization"]?.contains("head-token") == true)
            #expect(Self.asked(server) == ["HEAD \(Self.song)"])
        case .download:
            let kept = try await Self.download(from: server)
            #expect(kept == Self.sound, "the file is not whole")
            #expect(Self.asked(server) == ["HEAD \(Self.song)", "GET \(Self.song)"])
        }
        #expect(!server.requests.contains { $0.header("Range") == "bytes=0-0" }, "the file was asked for a byte")
    }

    @Test("HEAD finds the end at another host, and the sign-in stays behind", arguments: Way.allCases)
    func aRedirectIsFoundWithHead(way: Way) async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        defer { server.stop() }
        let elsewhere = server.url("/elsewhere.mp3", host: "localhost")
        server.reply { $0.path == Self.song ? .answer(.redirect(to: elsewhere.absoluteString)) : .answer(.file(Self.sound, type: "audio/mpeg")) }
        let questions = ["HEAD \(Self.song)", "HEAD /elsewhere.mp3"]
        switch way {
        case .stream:
            let plan = try await Self.plan(at: server)
            #expect(plan == .resolved(elsewhere, headers: [:]))
            #expect(Self.asked(server) == questions)
        case .download:
            let kept = try await Self.download(from: server)
            #expect(kept == Self.sound)
            #expect(Self.asked(server) == questions + ["GET /elsewhere.mp3"])
        }
        let foreign = server.requests.filter { $0.path == "/elsewhere.mp3" }
        #expect(foreign.allSatisfy { $0.header("Authorization") == nil && $0.header(GateHeader.name) == nil } == true,
                "the other host got the access")
    }

    /// A proxy in front of the server may take GET alone; nil closes the
    /// connection without an answer.
    @Test("where HEAD is turned away the end is asked once with a range, and a redirect is still found", arguments: [405, 501, 403, 500, nil] as [Int?])
    func aRefusedHeadAsksWithARange(status: Int?) async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        defer { server.stop() }
        let elsewhere = server.url("/elsewhere.mp3", host: "localhost")
        server.reply { request in
            if request.method == "HEAD" {
                guard let status else { return .hangUp }
                return .answer(.status(status))
            }
            return request.path == Self.song ? .answer(.redirect(to: elsewhere.absoluteString)) : .answer(.file(Self.sound, type: "audio/mpeg"))
        }
        let plan = try await Self.plan(at: server)
        #expect(plan == .resolved(elsewhere, headers: [:]), "the redirect was missed")
        #expect(server.requests.first?.method == "HEAD")
        let withRange = server.requests.filter { $0.method == "GET" && $0.path == Self.song }
        #expect(withRange.map { $0.header("Range") } == ["bytes=0-0"])
    }

    @Test("a refused sign-in is the answer, and nothing is asked a second time", arguments: [nil, "application/json"] as [String?])
    func aRefusalIsNotAskedAgain(type: String?) async throws {
        let headers: [(name: String, value: String)] = type.map { [(name: "Content-Type", value: $0)] } ?? []
        let server = try await LoopbackServer.start { _ in .answer(.status(401, headers: headers)) }
        defer { server.stop() }
        _ = try await Self.plan(at: server)
        #expect(Self.asked(server) == ["HEAD \(Self.song)"])
    }

    @Test("an end neither question finds gives no stream")
    func anUnknownEndBuildsNothing() async throws {
        let server = try await LoopbackServer.start { $0.method == "HEAD" ? .answer(.status(405)) : .hangUp }
        defer { server.stop() }
        #expect(try await Self.plan(at: server) == .unanswered)
    }

    @Test("every other source is asked with a range as before", arguments: ["/rest/stream.view?id=1", "/api/items/b1/file/1", "/Audio/s1/stream"])
    func otherSourcesKeepTheRange(path: String) async throws {
        let server = try await LoopbackServer.start { _ in .answer(.file(Self.sound, type: "audio/mpeg")) }
        defer { server.stop() }
        let url = server.url(path)
        #expect(try await ServerHeaders.endAddress(of: URLRequest(url: url)) == url)
        #expect(server.requests.map(\.method) == ["GET"] && server.requests.first?.header("Range") == "bytes=0-0")
    }
}
#endif
