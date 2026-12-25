// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
import UIKit
@testable import Maer

/// A server's picture is asked without the access. Only after a refusal by
/// the signed-in server it is asked once more, with the access in the
/// header; never in an address, over a redirect or at another host. Covers
/// kept under an address with the token stay readable.
@MainActor
@Suite(.ownStores)
struct CoverAccessTests {
    private static let absToken = "abs-tok-7", jellyfinToken = "jf-tok-7"

    private static func picture() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    private static func jellyfin(at address: String) -> JellyfinClient {
        JellyfinClient(serverURL: address, username: "u", password: nil, deviceId: "d", accessToken: Secret(jellyfinToken), userId: "user")
    }

    /// Asks the picture door for an address, signed in at the two clients.
    private static func ask(_ url: URL, _ abs: APIClient, _ jellyfin: JellyfinClient) async throws -> Int? {
        try await Artwork.$testAuthorization.withValue({ abs.imageAuthorization(for: $0) ?? jellyfin.imageAuthorization(for: $0) }) {
            try await Artwork.bytes(from: url).1?.statusCode
        }
    }

    /// A server that gives its pictures as `gives` says, by the request's
    /// `Authorization`.
    private static func server(_ gives: @escaping @Sendable (LoopbackServer.Request) -> LoopbackServer.Answer) async throws -> LoopbackServer {
        try await LoopbackServer.start { .answer(gives($0)) }
    }

    @Test("a cover, a large cover, an author's image and a Jellyfin picture are asked without the access, also from an address that still holds it")
    func theFirstRequestCarriesNoAccess() async throws {
        let picture = Self.picture()
        let server = try await Self.server { _ in .file(picture, type: "image/png") }
        defer { server.stop() }
        let abs = APIClient(baseURL: server.url("/abs"), token: Secret(Self.absToken))
        let jellyfin = Self.jellyfin(at: server.url("/jf").absoluteString)
        let kept = [server.url("/abs/api/items/li_2/cover?width=400&token=\(Self.absToken)"),
                    server.url("/jf/Items/it2/Images/Primary?maxWidth=600&ApiKey=\(Self.jellyfinToken)")]
        let asked = [abs.coverURL(forItemId: "li_1"), abs.largeCoverURL(forItemId: "li_1"), abs.authorImageURL(authorId: "aut_1"),
                     jellyfin.imageURL(itemId: "it1", maxWidth: 600)].compactMap { $0 } + kept
        try #require(asked.count == 6)
        for url in asked {
            let status = try await Self.ask(url, abs, jellyfin)
            #expect(status == 200, "\(url.path)")
        }
        #expect(server.requests.count == 6, "a picture was asked twice")
        for request in server.requests {
            #expect(request.header("Authorization") == nil, "\(request.path) was asked with the access")
            #expect(!request.target.contains("-tok-"), "the token stands in the address of \(request.path)")
        }
        #expect(server.requests.first?.query("width") == "400", "the form of the picture is lost")
    }

    @Test("a refusal leads to exactly one more request, with the access; the server's next picture is asked with it at once", arguments: [401, 403])
    func aRefusalAsksOnceWithTheAccess(status: Int) async throws {
        let picture = Self.picture()
        let server = try await Self.server { $0.header("Authorization") == nil ? .status(status) : .file(picture, type: "image/png") }
        defer { server.stop() }
        let abs = APIClient(baseURL: server.url("/abs"), token: Secret(Self.absToken))
        let jellyfin = Self.jellyfin(at: server.url("/jf").absoluteString)
        let cover = try #require(abs.coverURL(forItemId: "li_1")), next = try #require(abs.coverURL(forItemId: "li_2"))
        let first = try await Self.ask(cover, abs, jellyfin)
        #expect(first == 200)
        #expect(server.requests.map { $0.header("Authorization") } == [nil, "Bearer \(Self.absToken)"])
        let second = try await Self.ask(next, abs, jellyfin)
        #expect(second == 200)
        #expect(server.requests.count == 3, "every picture asks twice")
        // The other server at the same host is another one.
        let other = try await Self.ask(try #require(jellyfin.imageURL(itemId: "it1", maxWidth: 600)), abs, jellyfin)
        #expect(other == 200)
        #expect(server.requests.suffix(2).map { $0.header("Authorization")?.contains(Self.jellyfinToken) } == [nil, true])
        #expect(!server.requests.contains { $0.target.contains("-tok-") })
    }

    @Test("a refusal of the access too ends there and is not remembered; a missing picture and a signed-out client ask once")
    func whatAsksNoMore() async throws {
        let server = try await Self.server { $0.path.contains("li_gone") ? .status(404) : .status(401) }
        defer { server.stop() }
        let abs = APIClient(baseURL: server.url(), token: Secret(Self.absToken))
        let jellyfin = Self.jellyfin(at: server.url("/jf").absoluteString)
        let gone = try await Self.ask(try #require(abs.coverURL(forItemId: "li_gone")), abs, jellyfin)
        #expect(gone == 404)
        #expect(server.requests.count == 1, "a missing picture was asked again")
        let refused = try #require(abs.coverURL(forItemId: "li_no"))
        for _ in 0..<2 {
            let status = try await Self.ask(refused, abs, jellyfin)
            #expect(status == 401)
        }
        #expect(server.requests.dropFirst().map { $0.header("Authorization") == nil } == [true, false, true, false])
        let out = APIClient(baseURL: server.url(), token: nil)
        out.accessUnknown = true
        let before = server.requests.count
        let unread = try await Self.ask(refused, out, jellyfin)
        #expect(unread == 401)
        #expect(server.requests.count == before + 1, "an access that cannot be read holds the picture back or asks twice")
    }

    @Test("no other host gets the access: not a foreign picture that refuses, not a redirect before the refusal and not one after it")
    func noOtherHostGetsTheAccess() async throws {
        let elsewhere = try await Self.server { _ in .status(401) }
        defer { elsewhere.stop() }
        let away = elsewhere.url("/api/items/li_1/cover", host: "localhost").absoluteString
        let server = try await Self.server { request in
            if request.path.contains("li_open") { return .redirect(to: away) }
            return request.header("Authorization") == nil ? .status(401) : .redirect(to: request.path.contains("li_away") ? away : "/home.png")
        }
        defer { server.stop() }
        let abs = APIClient(baseURL: server.url(), token: Secret(Self.absToken))
        let jellyfin = Self.jellyfin(at: server.url("/jf").absoluteString)
        for url in [elsewhere.url("/api/items/li_1/cover"), server.url("/api/items/li_open/cover"),
                    server.url("/api/items/li_away/cover"), server.url("/api/items/li_home/cover")] {
            _ = try await Self.ask(url, abs, jellyfin)
        }
        #expect(elsewhere.requests.count == 2, "the precondition: the foreign picture and the open redirect were asked")
        #expect(elsewhere.requests.allSatisfy { $0.header("Authorization") == nil && !$0.target.contains("-tok-") }, "the access went to another host")
        #expect(server.requests.filter { $0.path.contains("li_open") }.allSatisfy { $0.header("Authorization") == nil },
                "a refusal of another host brought the access out")
        #expect(!server.requests.contains { $0.path == "/home.png" }, "the access went over a redirect")
    }

    @Test("the headers a person entered for the server go along with the first request and with the second")
    func theOwnHeadersGoAlong() async throws {
        let picture = Self.picture()
        let server = try await Self.server { $0.header("Authorization") == nil ? .status(403) : .file(picture, type: "image/png") }
        defer { server.stop() }
        let base = server.url()
        let abs = APIClient(baseURL: base, token: Secret(Self.absToken))
        let jellyfin = Self.jellyfin(at: server.url("/jf").absoluteString)
        let cover = try #require(abs.coverURL(forItemId: "li_1"))
        let headers = MemoryHeaderKeys()
        try await ServerHeaders.$witness.withValue(headers.keys()) {
            #expect(ServerHeaders.set([ServerHeaderRule.Header(name: "X-Guard", value: "let-me-in")], for: base))
            _ = try await Self.ask(cover, abs, jellyfin)
        }
        #expect(server.requests.map { $0.header("X-Guard") } == ["let-me-in", "let-me-in"])
    }

    @Test("the clients answer for pictures of their own server alone")
    func onlyTheOwnServersPictures() throws {
        let abs = APIClient(baseURL: try #require(URL(string: "https://home.example/abs")), token: Secret(Self.absToken))
        let jellyfin = Self.jellyfin(at: "https://home.example/jf")
        func access(_ address: String) -> String? {
            URL(string: address).flatMap { abs.imageAuthorization(for: $0) ?? jellyfin.imageAuthorization(for: $0) }
        }
        #expect(access("https://home.example/abs/api/items/li_1/cover?width=400") == "Bearer \(Self.absToken)")
        #expect(access("https://home.example/jf/Items/it1/Images/Primary")?.contains(Self.jellyfinToken) == true)
        for foreign in ["https://other.example/abs/api/items/li_1/cover", "https://home.example:8443/abs/api/items/li_1/cover",
                        "http://home.example/abs/api/items/li_1/cover", "https://home.example/api/items/li_1/cover",
                        "https://home.example/abs/api/items/li_1", "https://other.example/jf/Items/it1/Images/Primary",
                        "https://home.example/Items/it1/Images/Primary", "https://archive.org/services/img/a_book"] {
            #expect(access(foreign) == nil, "\(foreign) is asked with the access")
        }
    }

    @Test("a cover kept or cached under an address with the token is read under today's")
    func theKeptCoversStayReadable() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let cache = ImageCache(root: folder.url)
        let bytes = Self.picture()
        let abs = APIClient(baseURL: try #require(URL(string: "https://abs.example")), token: Secret(Self.absToken))
        let jellyfin = Self.jellyfin(at: "https://jf.example")
        let pairs = [(abs.coverURL(forItemId: "li_1"), "https://abs.example/api/items/li_1/cover?width=400&token=old"),
                     (abs.largeCoverURL(forItemId: "li_1"), "https://abs.example/api/items/li_1/cover?raw=1&token=old"),
                     (abs.authorImageURL(authorId: "aut_1"), "https://abs.example/api/authors/aut_1/image?token=old"),
                     (jellyfin.imageURL(itemId: "it1", maxWidth: 600), "https://jf.example/Items/it1/Images/Primary?maxWidth=600&ApiKey=old")]
        for (index, pair) in pairs.enumerated() {
            let today = try #require(pair.0), before = try #require(URL(string: pair.1))
            #expect(!today.absoluteString.contains("-tok-"), "today's address holds the token")
            if index == 0 {
                await cache.makePersistent(coverURL: before, data: bytes)
            } else {
                cache.set(try #require(UIImage(data: bytes)), data: bytes, for: before, startedAt: cache.invalidationCount(for: before))
                await cache.settleDisk()
            }
            #expect(ImageCache(root: folder.url).isCached(today), "\(today.path) has to load again")
        }
    }

    @Test("a cover a playlist kept with the access loses it when read, and the kept picture is found under the new address")
    func aCarriedCoverLosesTheAccess() throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let cache = ImageCache(root: folder.url)
        // A server's cover is asked with the access of today; an address of
        // anywhere else that carries one is not kept at all.
        let covers: [(kept: String, clean: String?)] = [
            ("https://abs.example/api/items/li_9/cover?width=400&token=old", "https://abs.example/api/items/li_9/cover?width=400"),
            ("https://jf.example/Items/it9/Images/Primary?ApiKey=old", "https://jf.example/Items/it9/Images/Primary"),
            ("https://cdn.example/show.jpg?token=x", nil),
            ("https://cdn.example/Die Höhle.jpg", "https://cdn.example/Die Höhle.jpg"),
        ]
        for (kept, clean) in covers {
            let row = Data(#"{"id":"li_9","title":"Buch","source":"library","coverURL":"\#(kept)"}"#.utf8)
            let read = try JSONDecoder().decode(CarriedItem.self, from: row)
            #expect(read.coverURL == clean)
            let blob: [String: Any] = ["li_9": ["title": "Buch", "source": "library", "cover": kept]]
            #expect(KeyValuePlaylistCarrier.snapshots(fromBlob: blob)["li_9"]?.coverURL == clean, "the key-value store hands on \(kept)")
            #expect(read.title == "Buch" && read.source == "library" && read.duration == nil)
            guard let clean else { continue }
            let before = try #require(URL(string: kept)), today = try #require(URL(string: clean))
            #expect(cache.testKey(for: before) == cache.testKey(for: today), "the picture has to load again")
        }
    }
}
#endif
