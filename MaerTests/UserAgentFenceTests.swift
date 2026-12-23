// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The identity of the app stands in ONE place. Before, every call site set
/// it by hand, twenty times and across three aliases, and four paths (the feed funnel, RSSProvider,
/// transcripts, Pocket Casts) went out without it. Now the three
/// paths to the outside set it, and only `AppUserAgent` names the header.
struct UserAgentFenceTests {
    private static func code(_ file: URL) throws -> String {
        SyncContractFenceTests.stripped(try SourceTree.text(file))
    }

    @Test("Identity: set when none is there; an existing one stays")
    func appliesOnlyWhenMissing() {
        var bare = URLRequest(url: URL(string: "https://example.org/feed")!)
        AppUserAgent.applyIfMissing(to: &bare)
        #expect(bare.value(forHTTPHeaderField: "User-Agent") == AppUserAgent.value)
        #expect(AppUserAgent.value.hasPrefix("Maer/") && AppUserAgent.value.contains("+https://maer.fm"),
                "MusicBrainz and Radio Browser require an identifying agent with a contact path")
        var named = URLRequest(url: URL(string: "https://example.org/feed")!)
        named.setValue("Probe/1", forHTTPHeaderField: "User-Agent")
        AppUserAgent.applyIfMissing(to: &named)
        #expect(named.value(forHTTPHeaderField: "User-Agent") == "Probe/1")
    }

    /// Whoever names the header sets a second identity; whoever calls `applyIfMissing`
    /// is a path to the outside and stands on the list.
    nonisolated static let ways: Set<String> = ["HTTP.swift", "Retry.swift", "FileDownloader.swift"]

    /// Every way out of the app, asked at a server of the case; the path
    /// names the way.
    @MainActor
    private static func askEveryWay(_ server: LoopbackServer, naming agent: String?, in own: OwnFolder) async throws {
        func request(_ url: URL) -> URLRequest {
            var request = URLRequest(url: url)
            if let agent { request.setValue(agent, forHTTPHeaderField: "User-Agent") }
            return request
        }
        for lane in [HTTP.Lane.api, .stream, .mass, .cookies] {
            _ = try await HTTP.data(for: request(server.url("/data-\(lane)")), lane: lane)
        }
        let (bytes, _) = try await HTTP.bytes(for: request(server.url("/bytes")))
        bytes.task.cancel()
        let (_, chunks) = try await HTTP.chunks(for: request(server.url("/chunks")), lane: .api)
        for try await _ in chunks {}
        var upload = request(server.url("/upload"))
        upload.httpMethod = "POST"
        _ = try await HTTP.upload(for: upload, fromFile: try own.write(Data("body".utf8), to: "body"))
        let flow = HTTP.SignInFlow()
        defer { flow.close() }
        _ = try await flow.data(for: request(server.url("/sign-in")))
        _ = try await flow.retryingData(for: request(server.url("/sign-in-again")))
        _ = try await RequestRetryPolicy.fetch(request(server.url("/fetch")))
        try await FileDownloader.shared.download(request: request(server.url("/file")), to: own.file("file"), onProgress: { _ in })
        let address = try #require(URL(string: "ws://127.0.0.1:\(server.port)/socket"))
        let socket = try HTTP.webSocket(for: request(address))
        socket.resume()
        await eventually("the socket asked") { server.requests.contains { $0.path == "/socket" } }
        socket.cancel()
    }

    @Test("every way out names the app, and one that names itself keeps its name", arguments: [nil, "Probe/1"] as [String?])
    @MainActor
    func everyWayNamesTheApp(_ agent: String?) async throws {
        let server = try await LoopbackServer.start { request in
            request.path == "/socket" ? .answer(.status(404)) : .answer(.file(Data(repeating: 7, count: 64), type: "audio/mpeg"))
        }
        defer { server.stop() }
        let own = try OwnFolder()
        defer { own.remove() }
        try await Self.askEveryWay(server, naming: agent, in: own)
        // This way takes an address and no request, so nobody names it.
        if agent == nil {
            let (file, _) = try await HTTP.download(from: server.url("/download"))
            try FileManager.default.removeItem(at: file)
        }
        let ways = ["/data-api", "/data-stream", "/data-mass", "/data-cookies", "/bytes", "/chunks", "/upload", "/sign-in",
                    "/sign-in-again", "/fetch", "/file", "/socket"] + (agent == nil ? ["/download"] : [])
        #expect(Set(server.requests.map(\.path)) == Set(ways))
        let others = server.requests.filter { $0.values("User-Agent") != [agent ?? AppUserAgent.value] }
        #expect(others.map(\.path) == [])
    }
}
#endif
