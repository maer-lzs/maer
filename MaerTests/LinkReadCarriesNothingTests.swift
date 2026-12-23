// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A link's read of a feed carries nothing of this device: no sign-in, no
/// headers it keeps for the server, no cookie. Measured at a host on the
/// loopback, with the device's read of the same feed as the control. The
/// cookie stands in the app's one jar under a path no other case asks for.
@MainActor
struct LinkReadCarriesNothingTests {
    static let feed = Data("<rss><channel><title>T</title></channel></rss>".utf8)

    @Test("a link's read sends no sign-in, no server header and no cookie; the device's own read of the same feed sends all three")
    func theReadCarriesNothing() async throws {
        let host = try HeaderRedirectMeasureTests.RecordingHost(body: Self.feed, contentType: "application/rss+xml")
        try await host.start()
        defer { host.stop() }
        let url = try #require(URL(string: "http://127.0.0.1:\(host.port)/feed-\(UUID().uuidString.prefix(8)).xml"))
        let key = PodcastIdentity.feedKey(url.absoluteString)
        let keys = ServerHeadersWayTests().headers(port: Int(host.port))
        let cookie = try #require(HTTPCookie(properties: [.domain: "127.0.0.1", .path: url.path, .name: "maer-probe",
                                                          .value: "c-\(UUID().uuidString.prefix(6))", .originURL: url]))
        HTTPCookieStorage.shared.setCookie(cookie)
        defer { HTTPCookieStorage.shared.deleteCookie(cookie) }

        func read(sendsAccess: Bool) async throws -> String {
            let before = host.recorded.count
            try await PodcastFeedAuth.$reading.withValue(FeedAccessUnknownTests.keychain(key, .value("user\nsecret"))) {
                try await ServerHeaders.$witness.withValue(keys.keys()) {
                    let request = try #require(PodcastSubscriptions.feedRequest(url, sendsAccess: sendsAccess))
                    _ = try await RequestRetryPolicy.fetch(request, once: true, carriesServerHeaders: sendsAccess)
                }
            }
            await ServerHeadersWayTests.until { host.recorded.count > before }
            return try #require(host.recorded.dropFirst(before).first)
        }

        let own = try await read(sendsAccess: true)
        try #require(own.contains("authorization: basic"), "the control: the device's read carries its sign-in")
        try #require(ServerHeadersWayTests.carried(own) == 1, "the control: the device's read carries the server's header")
        try #require(own.contains("cookie: maer-probe="), "the control: the device's read carries the host's cookie")

        let link = try await read(sendsAccess: false)
        #expect(!link.contains("authorization:"), "a link's read carried the sign-in")
        #expect(ServerHeadersWayTests.carried(link) == 0, "a link's read carried the header the device keeps for the server")
        #expect(!link.contains("cookie:"), "a link's read carried the host's cookie")
    }

    @Test("after a redirect to a server the device keeps headers for, a link's read sends neither them nor a cookie; the device's own read does")
    func aRedirectCarriesNothing() async throws {
        let origin = try HeaderRedirectMeasureTests.RecordingHost(body: Self.feed, contentType: "application/rss+xml")
        let target = try HeaderRedirectMeasureTests.RecordingHost(body: Self.feed, contentType: "application/rss+xml")
        try await origin.start()
        try await target.start()
        defer { origin.stop(); target.stop() }
        let goal = try #require(URL(string: "http://127.0.0.1:\(target.port)/feed-\(UUID().uuidString.prefix(8)).xml"))
        origin.redirect(to: goal)
        let start = try #require(URL(string: "http://127.0.0.1:\(origin.port)/start/feed.xml"))
        let keys = ServerHeadersWayTests().headers(port: Int(target.port))
        let cookie = try #require(HTTPCookie(properties: [.domain: "127.0.0.1", .path: goal.path, .name: "maer-hop",
                                                          .value: "h-\(UUID().uuidString.prefix(6))", .originURL: goal]))
        HTTPCookieStorage.shared.setCookie(cookie)
        defer { HTTPCookieStorage.shared.deleteCookie(cookie) }

        func read(sendsAccess: Bool) async throws -> String {
            let before = target.recorded.count
            try await ServerHeaders.$witness.withValue(keys.keys()) {
                let request = try #require(PodcastSubscriptions.feedRequest(start, sendsAccess: sendsAccess))
                _ = try await RequestRetryPolicy.fetch(request, once: true, carriesServerHeaders: sendsAccess)
            }
            await ServerHeadersWayTests.until { target.recorded.count > before }
            return try #require(target.recorded.dropFirst(before).first, "the redirect never reached its target")
        }

        let own = try await read(sendsAccess: true)
        try #require(ServerHeadersWayTests.carried(own) == 1, "the control: the device's read carries the target's header")
        try #require(own.contains("cookie: maer-hop="), "the control: the device's read carries the cookie")

        let link = try await read(sendsAccess: false)
        #expect(ServerHeadersWayTests.carried(link) == 0, "a link's read picked the target's header up at the redirect")
        #expect(!link.contains("cookie:"), "a link's read carried a cookie after the redirect")
    }

    @Test("a feed that means sign in says so, unless this device follows it; every other answer opens the show")
    func theReadsAnswer() {
        let show = PodcastShow(id: "feed:f", title: "T", author: nil, artworkURL: nil,
                               description: nil, feedURL: "https://f.example/feed.xml", episodes: [])
        #expect(SharedLinkOpener.feedRead(.show(show), follows: false) == .read)
        #expect(SharedLinkOpener.feedRead(.status(401), follows: false) == .signInNeeded)
        #expect(SharedLinkOpener.feedRead(.status(403), follows: false) == .signInNeeded)
        #expect(SharedLinkOpener.feedRead(.status(401), follows: true) == .failed,
                "a feed this device follows said it asks for a sign-in")
        #expect(SharedLinkOpener.feedRead(.status(404), follows: false) == .failed)
        #expect(SharedLinkOpener.feedRead(.status(500), follows: false) == .failed)
        #expect(SharedLinkOpener.feedRead(.failed(.timeout), follows: false) == .failed)
        #expect(SharedLinkOpener.feedRead(.accessUnknown, follows: false) == .failed)
    }

    @Test("the Basic header of a feed is built in one place for every way")
    func oneBasicHeader() {
        let present = PodcastFeedAuth.Access.present(user: "u", password: "p")
        #expect(PodcastFeedAuth.headers(for: present) == ["Authorization": "Basic dTpw"])
        #expect(PodcastFeedAuth.headers(for: .absent) == [:])
        #expect(PodcastFeedAuth.headers(for: .unknown) == nil)
    }

    @Test("the live open of a feed that refuses asks for a sign-in only while this device does not follow it", .ownStores)
    func theWiring() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(401)) }
        defer { server.stop() }
        let feed = server.url("/feed.xml").absoluteString
        KnownServers.remember(server.url().absoluteString, service: .maerSync)
        try await OwnPodcastStore.run { subs in
            let opener = SharedLinkOpener.live(knows: { _ in false })
            let unknown = await opener.browse(feed)
            #expect(unknown == .signInNeeded)
            #expect(!server.requests.isEmpty, "the feed was not asked")

            subs._testFeedFetcher = { .show(OwnPodcastStore.show($0.absoluteString)) }
            let subscribed = await subs.subscribe(urlString: feed, notesCloud: false)
            try #require(subscribed)
            let followed = await opener.browse(feed)
            #expect(followed == .failed, "a feed this device follows said it asks for a sign-in")
        }
    }
}
#endif
