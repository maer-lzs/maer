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
/// Subsonic server does: no redirect hands the sign-in to another host.
/// The player and the background downloads follow on their own, so the end
/// of a song's redirects is asked before they get an address.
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
            #expect(SignInReach.handsOn(from: token, to: try Self.url(handed)))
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
        let sent = try Self.url("https://cdn.example/rest/stream.view?id=1&\(Self.signedIn)")
        #expect(SignInReach.handsOn(from: token, to: sent), "a song is not asked there, not even without it")
        #expect(SignInReach.server(of: token) == URL(string: "https://music.example/base"))
        let plain = try Self.url("http://music.example/rest/stream.view?id=1&\(Self.signedIn)"), up = try Self.url("https://music.example/rest/stream.view")
        #expect(SignInReach.next(from: plain, to: up) == up, "the way up to https")
        for foreign in ["https://pod.example/e.mp3?t=1&s=2&u=3", "https://pod.example/rest/e.mp3?token=1",
                        "https://music.example/rest/stream.view?id=1"] {
            let address = try Self.url(foreign), target = try Self.url("https://cdn.example/e.mp3?t=1")
            #expect(!SignInReach.rides(in: address), "\(foreign) carries no sign-in of ours")
            #expect(SignInReach.next(from: address, to: target) == target && !SignInReach.handsOn(from: address, to: target))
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

    private static func song(id: String = "salted-\(UUID().uuidString)", tracks: Int = 1, seconds: Double = 60) -> LibraryItemDetail {
        LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(metadata: nil, duration: seconds * Double(tracks), chapters: nil, tracks: (0..<tracks).map {
                ABSAudioTrack(index: $0, startOffset: seconds * Double($0), duration: seconds, contentUrl: "\($0 + 1)", metadata: nil)
            }),
            userMediaProgress: nil)
    }

    private static func player(at server: LoopbackServer) -> PlayerViewModel {
        PlayerViewModel(provider: SaltedSource(base: server.url()), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
    }

    /// What the server does with a song.
    nonisolated enum Way: CaseIterable, Sendable {
        /// Sends it to its new name, with the whole query.
        case moved
        /// Sends it to a page elsewhere that gets the address asked for.
        case page
        /// Sends it to a storage service with an address of that service.
        case storage
        /// Sends it on at its own host, with the whole query.
        case itself

        /// Where the song ends, nil where the sign-in would go along.
        var plays: Bool { self == .storage || self == .itself }

        func answer(_ request: LoopbackServer.Request, port: UInt16) -> String {
            let query = request.target.split(separator: "?").last.map(String.init) ?? ""
            return switch self {
            case .moved: "http://localhost:\(port)\(request.target)"
            case .page: "http://localhost:\(port)/login?rd=" + (request.target.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
            case .storage: "http://localhost:\(port)/bucket/1.caf?signature=ff"
            case .itself: "http://127.0.0.1:\(port)/files/1.caf?\(query)"
            }
        }

        func sentence(_ port: UInt16) -> String {
            (self == .moved ? ForeignRedirect.moved(to: "localhost:\(port)") : .signInAhead).sentence
        }
    }

    /// A server that answers `sound` where a song ends, after sending every
    /// one, or the ones `sends` names, the way it does.
    private static func server(_ way: Way, sound: Data, sends: @escaping @Sendable (LoopbackServer.Request) -> Bool = { _ in true }) async throws -> LoopbackServer {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        let port = server.port
        server.reply { request in
            isOwn(request) && request.path.hasPrefix("/rest/") && sends(request)
                ? .answer(.redirect(to: way.answer(request, port: port))) : .answer(.file(sound, type: "audio/x-caf"))
        }
        return server
    }

    private nonisolated static func isOwn(_ request: LoopbackServer.Request) -> Bool {
        request.header("Host")?.hasPrefix("localhost") != true
    }

    /// What reached the other host, and what of it holds a part of the
    /// sign-in: the token or the salt, the user name in its item.
    private static func elsewhere(_ server: LoopbackServer) -> (all: Int, signedIn: [String]) {
        let there = server.requests.filter { !isOwn($0) }
        return (there.count, there.map(\.target).filter { target in
            ["0a1b", "salt", "listener"].contains { target.lowercased().contains($0) }
        })
    }

    @Test("a song goes on where its server sends it, but the sign-in in its address reaches no other host: there it is not asked, and the title says why",
          .needsAudio, arguments: Way.allCases, [true, false])
    func aSongKeepsItsSignIn(way: Way, headers: Bool) async throws {
        let server = try await Self.server(way, sound: try Data(contentsOf: try TickWorkTests().tone(seconds: 60)))
        defer { server.stop() }
        let model = Self.player(at: server)
        defer { model.stop() }
        let keys = headers ? GateHeader.headers(port: Int(server.port)) : MemoryHeaderKeys()
        await ServerHeaders.$witness.withValue(keys.keys()) {
            await model.load(item: Self.song())
            model.player?.volume = 0
            model.play()
            if way.plays {
                await eventually("the song plays", within: .seconds(30)) { model.currentTime > 0.2 }
            }
        }
        let there = Self.elsewhere(server)
        #expect(there.signedIn.isEmpty, "the other host got the sign-in: \(there.signedIn.count) of \(there.all) requests")
        if way.plays {
            #expect(model.currentTime > 0.2, "the song no longer plays")
            #expect((there.all > 0) == (way == .storage))
        } else {
            #expect(there.all == 0, "the other host was asked \(there.all) times")
            #expect(model.player == nil, "a stream was built")
            #expect(model.sourceHint == .cannotPlay(way.sentence(server.port)), "it says \(String(describing: model.sourceHint))")
        }
    }

    @Test("a song that would take the sign-in elsewhere is no lost song: playback stops before it with the sentence, and the next play asks again",
          .needsAudio)
    func aLaterSongStopsPlayback() async throws {
        let tone = try HeaderRedirectMeasureTests.tone()
        let server = try await Self.server(.moved, sound: tone) { $0.query("id") == "2" }
        defer { server.stop() }
        let model = Self.player(at: server)
        defer { model.stop() }
        try await ServerHeaders.$witness.withValue(MemoryHeaderKeys().keys()) {
            await model.load(item: Self.song(id: "sub:album:\(UUID().uuidString)", tracks: 3, seconds: 1))
            await model._testPlansSettled()
            try #require(model.isMusicItem, "the precondition: a song")
            #expect(model._testQueuedTracks() == [0], "a song behind the refused one is in the queue")
            model.player?.volume = 0
            model.play()
            await eventually("playback stops before the second song", within: .seconds(30)) { !model.isPlaying }
            #expect(model.sourceHint == .cannotPlay(Way.moved.sentence(server.port)), "it says \(String(describing: model.sourceHint))")
            #expect(model.currentTime == 1, "playback stands at \(model.currentTime) s")
            #expect(Self.elsewhere(server).all == 0, "the other host was asked")
            // The server no longer sends it away.
            server.reply { _ in .answer(.file(tone, type: "audio/x-caf")) }
            model.play()
            await eventually("the next play asks again", within: .seconds(30)) { model._testQueuedTracks().first == 1 }
        }
    }

    @Test("an album whose first song would take the sign-in elsewhere does not run through its songs", .needsAudio)
    func theFirstSongIsNotPassed() async throws {
        let server = try await Self.server(.moved, sound: try HeaderRedirectMeasureTests.tone())
        defer { server.stop() }
        let model = Self.player(at: server)
        defer { model.stop() }
        await ServerHeaders.$witness.withValue(MemoryHeaderKeys().keys()) {
            await model.load(item: Self.song(id: "sub:album:\(UUID().uuidString)", tracks: 3, seconds: 1))
            #expect(!model.leavesItsLostSong, "the songs behind it end the same way")
            await model.goesPastTheUnbuiltSong()
        }
        #expect(model.sourceHint == .cannotPlay(Way.moved.sentence(server.port)), "it says \(String(describing: model.sourceHint))")
        #expect(Self.elsewhere(server).all == 0)
    }

    @Test("a song whose end nobody answers is not asked with the sign-in; one its own server refuses in words goes to the player as before", .needsAudio)
    func anUnknownEndIsNoAddress() async throws {
        let server = try await LoopbackServer.start { _ in .hangUp }
        defer { server.stop() }
        let model = Self.player(at: server)
        defer { model.stop() }
        await ServerHeaders.$witness.withValue(MemoryHeaderKeys().keys()) {
            await model.load(item: Self.song())
            #expect(model.player == nil, "a stream was built at an address whose end is unknown")
            server.reply { _ in .answer(.json(#"{"subsonic-response":{"status":"failed","error":{"code":70}}}"#)) }
            await model.load(item: Self.song())
        }
        let asset = try #require(model.player?.currentItem?.asset as? AVURLAsset, "a song that is gone no longer fails as a song does")
        #expect(asset.url.path == "/rest/stream.view")
    }

    @Test("a download goes on where its server sends it, and the sign-in in its address reaches no other host", arguments: Way.allCases)
    func aDownloadKeepsItsSignIn(way: Way) async throws {
        let sound = Data(repeating: 7, count: 4096)
        let server = try await Self.server(way, sound: sound)
        let own = OwnDefaults(), place = FileManager.default.temporaryDirectory.appendingPathComponent("song-\(UUID().uuidString).caf")
        let downloader = FileDownloader(identifier: "own-\(UUID().uuidString)", defaults: own.defaults)
        defer { server.stop(); downloader.testEndSession(); own.remove(); try? FileManager.default.removeItem(at: place) }
        let request = URLRequest(url: server.url("/rest/stream.view?id=1&\(Self.signedIn)"))
        var failure: (any Error)?
        await ServerHeaders.$witness.withValue(MemoryHeaderKeys().keys()) {
            do { try await downloader.download(request: request, to: place, onProgress: { _ in }) } catch { failure = error }
        }
        let there = Self.elsewhere(server)
        #expect(there.signedIn.isEmpty, "the other host got the sign-in: \(there.signedIn.count) of \(there.all) requests")
        if way.plays {
            #expect(failure == nil, "\(String(describing: failure))")
            #expect(try Data(contentsOf: place) == sound)
        } else {
            #expect(there.all == 0, "the other host was asked \(there.all) times")
            let error = try #require(failure, "a file was kept")
            #expect(ErrorSentence.of(error) == way.sentence(server.port))
            #expect(!FileManager.default.fileExists(atPath: place.path))
        }
    }

    /// Counted at the song's address: the same question arrives once more
    /// where the server sends it on to.
    private static func asksForTheEnd(_ server: LoopbackServer) -> Int {
        server.requests.count { $0.path.hasPrefix("/rest/") && $0.header("Range") == "bytes=0-0" }
    }

    @Test("a song is asked for the end of its redirects once, also at a server without headers, and its plan is found under the next salt",
          .needsAudio, arguments: [true, false])
    func everySongIsAskedAheadOnce(headers: Bool) async throws {
        let sound = try Data(contentsOf: try TickWorkTests().tone(seconds: 60))
        let server = try await Self.server(to: "127.0.0.1", body: sound, type: "audio/x-caf")
        defer { server.stop() }
        let model = Self.player(at: server)
        let keys = headers ? GateHeader.headers(port: Int(server.port)) : MemoryHeaderKeys()
        await ServerHeaders.$witness.withValue(keys.keys()) {
            await model.load(item: Self.song())
        }
        defer { model.stop() }
        let asset = try #require(model.player?.currentItem?.asset as? AVURLAsset, "no stream was built")
        #expect(asset.url.path == "/elsewhere")
        #expect(Self.asksForTheEnd(server) == 1, "a song costs another number of requests")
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
            return try await ServerHeaders.end(of: asked, server: entry)
        }
        let found = try #require(end)
        #expect(found.url?.path == "/elsewhere" && found.url?.host == host)
        #expect(found.allowsCellularAccess == cellular, "a download for Wi-Fi only may go over cellular")
        #expect(found.allowsExpensiveNetworkAccess == cellular, "a download for Wi-Fi only may go over the hotspot of a phone")
    }
}
#endif
