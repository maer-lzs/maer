// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import os
import Testing
@testable import Maer

/// Every way a source sends asks for the consent at its own door, and a
/// server's own headers travel to a public plain http address only with it.
struct CleartextDoorTests {
    /// Every function of a text with its head (from `func` to the opening
    /// brace) and its body, read to its matching brace.
    static func functions(in text: String) -> [(name: String, head: String, body: String)] {
        var found: [(name: String, head: String, body: String)] = []
        var search = text.startIndex
        while let head = text.range(of: "func ", range: search..<text.endIndex) {
            search = head.upperBound
            let rest = text[head.upperBound...]
            let name = String(rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
            guard let open = rest.firstIndex(of: "{") else { break }
            var depth = 0
            var index = open
            var end: String.Index?
            while index < text.endIndex {
                if text[index] == "{" { depth += 1 }
                if text[index] == "}" { depth -= 1; if depth == 0 { end = index; break } }
                index = text.index(after: index)
            }
            guard let end else { break }
            found.append((name, String(text[head.lowerBound..<open]), String(text[open...end])))
        }
        return found
    }

    @Test("the stream and picture addresses of a public plain address exist only with the consent; over https always")
    func theMediaAddressesAsk() throws {
        let host = "media-\(UUID().uuidString.prefix(8).lowercased()).example.com"
        let open = try #require(URL(string: "http://\(host)"))
        let abs = APIClient(baseURL: open)
        let sub = try #require(SubsonicClient(serverURL: "http://\(host)/sub", username: "hoerer", password: "feldwert-9"))
        let jelly = JellyfinClient(serverURL: "http://\(host)", username: "hoerer", password: nil, deviceId: "d-media",
                                   accessToken: Secret("marke-7"), userId: "u")
        func all() -> [URL?] {
            [abs.streamURL(forContentPath: "/api/items/b/file/1"), abs.coverURL(forItemId: "b"),
             abs.authorImageURL(authorId: "a"), sub.mediaURL("stream", ["id": "s"]),
             jelly.streamURL(songId: "s"), jelly.imageURL(itemId: "i", maxWidth: 100)]
        }
        #expect(all().allSatisfy { $0 == nil }, "addresses without the consent: \(all().compactMap { $0?.host })")
        for address in [open.absoluteString, "http://\(host)/sub"] { CleartextConsent.give(address) }
        defer { for address in [open.absoluteString, "http://\(host)/sub"] { CleartextConsent.forget(address) } }
        #expect(all().allSatisfy { $0 != nil }, "the consent gave no address")
        let safe = APIClient(baseURL: try #require(URL(string: "https://safe-\(host)")))
        #expect(safe.streamURL(forContentPath: "/api/items/b/file/1") != nil, "https asked for a consent")
    }

    /// The code of the sources that send, the sign-in of the form, and the
    /// renewal of the account's access.
    static let doors = ["Sources/Networking/APIClient.swift", "Sources/Networking/SubsonicClient.swift",
                        "Sources/Networking/JellyfinClient.swift", "Sources/Networking/GPodderClient.swift",
                        "Sources/Networking/PinchflatClient.swift", "Sources/ViewModels/AuthViewModel.swift",
                        "Sources/Networking/TokenRenewal.swift"]

    @Test("the sign-in of Audiobookshelf sends nothing to a public plain address without the consent")
    func theSignInAsks() async throws {
        let base = try #require(URL(string: "http://signin-\(UUID().uuidString.prefix(8).lowercased()).example.com"))
        await #expect(throws: CleartextRefusal.self) {
            _ = try await APIClient(baseURL: base).login(username: "hoerer", password: "geheim-42")
        }
    }

    @Test("a server's own headers go out only where the consent allows: never to a public plain address without it")
    func theHeadersFollowTheConsent() throws {
        func entry(_ address: String) throws -> ServerHeaderRule.Entry {
            ServerHeaderRule.Entry(base: try #require(URL(string: address)), headers: [.init(name: "X-Gate", value: "v")])
        }
        let all = [try entry("https://safe.example.com"), try entry("http://open.example.com"),
                   try entry("http://192.168.1.20"), try entry("http://agreed.example.com")]
        let kept = ServerHeaderRule.consented(all) { $0 != "http://open.example.com" }
        #expect(kept.map(\.base.absoluteString) == ["https://safe.example.com", "http://192.168.1.20", "http://agreed.example.com"],
                "kept: \(kept.map(\.base.absoluteString))")
    }

    /// The table holds a server at a public plain address and one at home;
    /// the person agreed to neither, so only the one at home may be reached.
    @Test("the ways out lay no header on a server without the consent; the form still shows it")
    func theWaysOutReadTheConsentedList() async throws {
        let unique = UUID().uuidString.prefix(8).lowercased()
        let open = try #require(URL(string: "http://gate-\(unique).example.com"))
        let home = try #require(URL(string: "http://gate-\(unique).home.arpa"))
        let header = ServerHeaderRule.Header(name: "X-Gate", value: "geheim-7")
        try await ServerHeaders.$witness.withValue(MemoryHeaderKeys().keys()) {
            for base in [open, home] { #expect(ServerHeaders.set([header], for: base)) }
            func laid(on base: URL) -> String? {
                var request = URLRequest(url: base.appendingPathComponent("api/me"))
                ServerHeaders.apply(to: &request)
                return request.value(forHTTPHeaderField: header.name)
            }
            #expect(laid(on: home) == header.value, "the precondition: a server with the consent gets its header")
            #expect(laid(on: open) == nil, "a request without the consent carries the header")
            #expect(ServerHeaders.needsPlan(home) && !ServerHeaders.needsPlan(open), "a stream without the consent waits for its headers")
            #expect(await ServerHeaders.stream(for: open.appendingPathComponent("a.mp3"), sourceHeaders: [:]) == .plain)
            let atHome = try followed(to: home, header: header.name)
            let atOpen = try followed(to: open, header: header.name)
            #expect(atHome == header.value, "the precondition: a redirect brings the header of its target")
            #expect(atOpen == nil, "a redirect brings the header without the consent")
            #expect(ServerHeaders.stored(for: open) == [header], "the form no longer shows the header")
        }
    }

    /// The header the request of a redirect to `target` carries.
    private func followed(to target: URL, header: String) throws -> String? {
        let start = try #require(URL(string: "https://start.example.com/a"))
        let answer = try #require(HTTPURLResponse(url: start, statusCode: 302, httpVersion: nil, headerFields: nil))
        // Never resumed: the rule of the redirect is asked by hand.
        let task = URLSession.shared.dataTask(with: start)
        defer { task.cancel() }
        let next = OSAllocatedUnfairLock<URLRequest?>(initialState: nil)
        RedirectGuard.following().urlSession(.shared, task: task, willPerformHTTPRedirection: answer,
                                             newRequest: URLRequest(url: target)) { request in next.withLock { $0 = request } }
        return try #require(next.withLock { $0 }).value(forHTTPHeaderField: header)
    }

    @Test("a refusal for want of the consent has its own sentence and a line in the log with the host")
    func theRefusalIsItsOwnCase() throws {
        let host = "refused-\(UUID().uuidString.prefix(8).lowercased()).example.com"
        let since = Date()
        #expect(ErrorSentence.of(CleartextRefusal(host: host))
                == String(localized: "This server is reached without encryption. Please confirm it briefly in the settings."),
                "the refusal says the fallback")
        let lines = try AppLogLines.library(since: since, prefix: "CLEARTEXT refused")
        #expect(lines.contains { $0.contains("host=\(host)") }, "the refusal is silent: \(lines)")
    }
}
#endif
