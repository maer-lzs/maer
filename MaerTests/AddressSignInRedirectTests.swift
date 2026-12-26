// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Testing
@testable import Maer

/// An address that carries the sign-in itself, as every address of a
/// Subsonic server does: where the app follows a redirect itself, none
/// hands the sign-in to another host. The player and the background
/// downloads follow on their own.
@MainActor
@Suite(.ownStores)
struct AddressSignInRedirectTests {
    private nonisolated static let signedIn = "u=listener&t=0a1b&s=salt&v=1.16.1&c=Maer&f=json"

    private static func url(_ text: String) throws -> URL { try #require(URL(string: text)) }

    @Test("the rule: a Subsonic address goes on as named at its own host, without its sign-in at another, and not where the sign-in hides elsewhere")
    func theRule() throws {
        let token = try Self.url("https://music.example/base/rest/stream.view?id=1&\(Self.signedIn)")
        let key = try Self.url("https://music.example/rest/getCoverArt.view?id=1&apiKey=key7&v=1.16.1&c=Maer")
        for asked in [token, key] {
            #expect(SignInReach.rides(in: asked))
            for whole in ["https://MUSIC.example/other", "https://music.example:8443/rest/stream.view?id=1&\(Self.signedIn)",
                          "https://store.example/songs/1.mp3?signature=ff&expires=9"] {
                let target = try Self.url(whole)
                #expect(SignInReach.next(from: asked, to: target) == target, "the server itself, or a storage service that gets nothing of the sign-in")
            }
        }
        #expect(SignInReach.next(from: token, to: try Self.url("https://cdn.example/rest/stream.view?id=1&\(Self.signedIn)"))
                == URL(string: "https://cdn.example/rest/stream.view?id=1&v=1.16.1&c=Maer&f=json"))
        #expect(SignInReach.next(from: key, to: try Self.url("https://cdn.example/rest/getCoverArt.view?apiKey=key7")) == URL(string: "https://cdn.example/rest/getCoverArt.view"))
        for handed in ["http://music.example/rest/stream.view?id=1&\(Self.signedIn)", "http://cdn.example/rest/stream.view?id=1&\(Self.signedIn)",
                       "https://cdn.example/0A1B/1.mp3", "https://cdn.example/listener/1.mp3?x=0a1b", "https://salt@cdn.example/1.mp3",
                       "https://cdn.example/1.mp3?x=salty", "https://cdn.example/go?to=https%253A%252F%252Fa.example%252F%253Ft%253D0a1b"] {
            #expect(SignInReach.next(from: token, to: try Self.url(handed)) == nil, "\(handed) carries a part of the sign-in")
        }
        #expect(SignInReach.next(from: key, to: try Self.url("https://cdn.example/1.mp3?token=key7")) == nil)
        #expect(SignInReach.next(from: key, to: try Self.url("https://cdn.example/key7/1.mp3")) == nil)
        // Nobody signs in with a name alone, and a short one is part of many addresses.
        for named in ["https://listener.example/listeners/1.mp3", "https://cdn.example/listener/1.mp3", "http://cdn.example/Listener/1.mp3?signature=ff",
                      "https://cdn.example/1.mp3?user=Listener", "https://listener@cdn.example/1.mp3"] {
            let target = try Self.url(named)
            #expect(SignInReach.next(from: token, to: target) == target, "\(named) holds the name alone")
        }
        // The part of the sign-in itself goes, and nothing beside it.
        #expect(SignInReach.next(from: token, to: try Self.url("https://cdn.example/listener/1.mp3?u=Listener&s=9&signature=ff"))
                == URL(string: "https://cdn.example/listener/1.mp3?s=9&signature=ff"))
        let plain = try Self.url("http://music.example/rest/stream.view?id=1&\(Self.signedIn)"), up = try Self.url("https://music.example/rest/stream.view")
        #expect(SignInReach.next(from: plain, to: up) == up, "the way up to https")
        for foreign in ["https://pod.example/e.mp3?t=1&s=2&u=3", "https://pod.example/rest/e.mp3?token=1",
                        "https://music.example/rest/stream.view?id=1"] {
            let address = try Self.url(foreign), target = try Self.url("https://cdn.example/e.mp3?t=1")
            #expect(!SignInReach.rides(in: address), "\(foreign) carries no sign-in of ours")
            #expect(SignInReach.next(from: address, to: target) == target)
        }
    }

    /// Sends every address of the server's Subsonic interface on to
    /// `/elsewhere` under `host`, with its query or, when the server `strips`
    /// it, without, and answers there with `body`.
    private static func server(to host: String, strips: Bool = false, body: Data, type: String) async throws -> LoopbackServer {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        let target = server.url("/elsewhere", host: host).absoluteString
        server.reply { request in
            request.path.hasPrefix("/rest/")
                ? .answer(.redirect(to: strips ? target : target + "?" + (request.target.split(separator: "?").last.map(String.init) ?? "")))
                : .answer(.file(body, type: type))
        }
        return server
    }

    private static func arrivals(_ server: LoopbackServer) -> Int {
        server.requests.count { $0.path == "/elsewhere" }
    }

    @Test("a cover is followed everywhere, and the sign-in goes along at the own host alone",
          arguments: [("127.0.0.1", false), ("localhost", false), ("localhost", true)])
    func aCoverStaysAtItsHost(host: String, strips: Bool) async throws {
        let server = try await Self.server(to: host, strips: strips, body: Data("picture".utf8), type: "image/png")
        defer { server.stop() }
        let answer = try await HTTP.data(from: server.url("/rest/getCoverArt.view?id=1&\(Self.signedIn)"), lane: .cover)
        #expect(Self.arrivals(server) == 1 && answer.1?.statusCode == 200, "a cover kept elsewhere is not fetched")
        let arrived = try #require(server.requests.last)
        #expect(["u", "t", "s"].allSatisfy { (arrived.query($0) != nil) == (host == "127.0.0.1") }, "\(host) was asked at \(arrived.path) with the wrong query")
        // An address without a sign-in goes on as before.
        _ = try await HTTP.data(from: server.url("/rest/getCoverArt.view?id=1"), lane: .cover)
        #expect(Self.arrivals(server) == 2)
    }

    /// A source whose addresses carry a sign-in with a salt that is new with
    /// every call, as the Subsonic client builds them.
    private final class SaltedSource: AudioProvider {
        let base: URL
        private var calls = 0
        init(base: URL) { self.base = base }
        var providerId: String { "salted" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [Maer.LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { throw ItemNotHere.fileGone }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? {
            calls += 1
            return URL(string: "\(base.absoluteString)/rest/stream.view?id=\(contentPath)&u=listener&t=0a1b&s=salt\(calls)&v=1.16.1&c=Maer&f=json")
        }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    private static func song() -> LibraryItemDetail {
        LibraryItemDetail(
            id: "salted-\(UUID().uuidString)",
            media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: [
                ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: "1", metadata: nil),
            ]),
            userMediaProgress: nil)
    }

    /// Counted at the song's address: the same question arrives once more
    /// where the server sends it on to.
    private static func asksForTheEnd(_ server: LoopbackServer) -> Int {
        server.requests.count { $0.path.hasPrefix("/rest/") && $0.header("Range") == "bytes=0-0" }
    }

    @Test("a stream is asked for the end of its redirects only at a server with headers, whose plan is found under the next salt",
          .needsAudio, arguments: [true, false])
    func onlyAServerWithHeadersIsAskedAhead(headers: Bool) async throws {
        let sound = try Data(contentsOf: try TickWorkTests().tone(seconds: 60))
        let server = try await Self.server(to: "127.0.0.1", body: sound, type: "audio/x-caf")
        defer { server.stop() }
        let model = PlayerViewModel(provider: SaltedSource(base: server.url()),
                                    localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let keys = headers ? GateHeader.headers(port: Int(server.port)) : MemoryHeaderKeys()
        await ServerHeaders.$witness.withValue(keys.keys()) {
            await model.load(item: Self.song())
        }
        defer { model.stop() }
        let asset = try #require(model.player?.currentItem?.asset as? AVURLAsset, "no stream was built")
        #expect(asset.url.path == (headers ? "/elsewhere" : "/rest/stream.view"))
        #expect(Self.asksForTheEnd(server) == (headers ? 1 : 0), "a song costs a request it does not need")
    }

    @Test("a download for Wi-Fi only stays one at the end of a server's redirects, there and at another host",
          arguments: ["127.0.0.1", "localhost"], [true, false])
    func theEndKeepsWiFiOnly(host: String, cellular: Bool) async throws {
        let server = try await Self.server(to: host, strips: true, body: Data(repeating: 7, count: 64), type: "audio/mpeg")
        defer { server.stop() }
        var request = URLRequest(url: server.url("/rest/stream.view?id=1&\(Self.signedIn)"))
        request.allowsCellularAccess = cellular
        request.allowsExpensiveNetworkAccess = cellular
        let asked = request
        let end = try await ServerHeaders.$witness.withValue(GateHeader.headers(port: Int(server.port)).keys()) {
            let entry = try #require(ServerHeaders.outgoing().flatMap { ServerHeaderRule.entry(for: server.url(), in: $0) })
            return await ServerHeaders.end(of: asked, server: entry)
        }
        let found = try #require(end)
        #expect(found.url?.path == "/elsewhere" && found.url?.host == host)
        #expect(found.allowsCellularAccess == cellular, "a download for Wi-Fi only may go over cellular")
        #expect(found.allowsExpensiveNetworkAccess == cellular, "a download for Wi-Fi only may go over the hotspot of a phone")
    }
}
#endif
