// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A Pinchflat server that redirects: its route token stands in the address
/// and its login in the request, so neither leaves the server's own host.
/// `127.0.0.1` is the server, `localhost` at the same port the other host.
@MainActor
@Suite(.serialized, .ownStores)
struct PinchflatRedirectTests {
    nonisolated private static let feeds = ["https://tube.example/sources/1/feed.xml", "https://tube.example/sources/2/feed.xml"]

    nonisolated private static var list: LoopbackServer.Reply {
        let outlines = feeds.map { #"<outline type="rss" text="Channel" xmlUrl="\#($0)"/>"# }.joined()
        return .answer(.file(Data(#"<?xml version="1.0"?><opml version="2.0"><body>\#(outlines)</body></opml>"#.utf8), type: "text/xml"))
    }

    nonisolated private static func atTheOther(_ request: LoopbackServer.Request) -> Bool {
        request.header("Host")?.hasPrefix("localhost") == true
    }

    /// The other host lists the channels to whoever comes.
    nonisolated private static func moved(_ way: ForeignRedirectTests.Way, port: UInt16) -> @Sendable (LoopbackServer.Request) -> LoopbackServer.Reply {
        { atTheOther($0) ? list : .answer(.redirect(to: way.target(of: $0, port: port))) }
    }

    @Test("the token and the login stay with the server when it redirects to another host, and the error says what the redirect is",
          arguments: ForeignRedirectTests.Way.allCases)
    func theTokenStays(way: ForeignRedirectTests.Way) async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        defer { server.stop() }
        server.reply(Self.moved(way, port: server.port))
        var caught: (any Error)?
        do {
            _ = try await PinchflatClient.fetchFeedURLs(base: server.url(), token: "route-7", login: (user: "anna", password: "word-7"))
        } catch {
            caught = error
        }
        #expect((caught as? any SaysForeignRedirect)?.foreignRedirect == way.finding(port: server.port), "\(String(describing: caught))")
        #expect(server.requests.count == 1 && server.requests.first?.query("route_token") == "route-7", "the precondition: the server got its token")
        #expect(!server.requests.contains(where: Self.atTheOther), "another host was asked")
    }

    @Test("a server that moved takes nothing away: the channels, the address and the sign-in stay, and the same server goes on once it answers itself")
    func nothingIsLost() async throws {
        let server = try await LoopbackServer.start { _ in Self.list }
        defer { server.stop() }
        try await OwnPodcastStore.run { subs in
            AppStorageKeys.set(true, for: AppStorageKeys.pinchflatEnabled)
            try #require(PinchflatClient.setServer(url: server.url(), routeToken: "route-7", user: "anna", password: "word-7"))
            subs._testFeedFetcher = { .show(OwnPodcastStore.show($0.absoluteString)) }
            try #require(try await PinchflatSync.mirror() == 2, "the precondition: both channels stand")
            server.reply(Self.moved(.moved, port: server.port))
            await #expect(throws: (any Error).self) { _ = try await PinchflatSync.mirror() }
            #expect(Set(subs.shows.map(\.feedURL)) == Set(Self.feeds))
            #expect(PinchflatClient.serverURL == server.url(), "the app moved to the new address by itself")
            #expect(PinchflatClient.routeToken(host: "127.0.0.1") == "route-7")
            #expect(PinchflatClient.credentials(host: "127.0.0.1")?.password == "word-7")
            #expect(!server.requests.contains(where: Self.atTheOther))
            server.reply { _ in Self.list }
            #expect(try await PinchflatSync.mirror() == 2)
        }
    }

    @Test("the same host at another port is followed with the token as before")
    func anotherPortGoesOn() async throws {
        let new = try await LoopbackServer.start { _ in Self.list }
        defer { new.stop() }
        let port = new.port
        let old = try await LoopbackServer.start { .answer(.redirect(to: "http://127.0.0.1:\(port)\($0.target)")) }
        defer { old.stop() }
        #expect(try await PinchflatClient.fetchFeedURLs(base: old.url(), token: "route-7", login: nil) == Self.feeds)
        #expect(new.requests.map { $0.query("route_token") } == ["route-7"])
    }
}
#endif
