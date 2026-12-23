// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The session of one sign-in flow keeps the server's cookies to itself,
/// and its requests follow no redirect.
struct SignInFlowSessionTests {

    @Test("a cookie the server sets in a sign-in comes back within the flow, never in the shared store and never in the next flow")
    func flowCookiesStayApart() async throws {
        let name = "flow-\(UUID().uuidString.prefix(8))"
        let server = try await LoopbackServer.start { _ in
            .answer(.status(200, headers: [("Set-Cookie", "\(name)=start; Path=/")]))
        }
        defer { server.stop() }
        let request = URLRequest(url: server.url("/auth/openid"))
        let flow = HTTP.SignInFlow()
        defer { flow.close() }
        _ = try await flow.data(for: request)
        _ = try await flow.data(for: request)
        let sent = server.requests.map { $0.header("Cookie") ?? "" }
        #expect(sent == ["", "\(name)=start"], "the flow lost the cookie of its start")

        let next = HTTP.SignInFlow()
        defer { next.close() }
        _ = try await next.data(for: request)
        #expect(server.requests.last?.header("Cookie") == nil, "the next sign-in carries the cookie of the one before")
        let shared = (HTTPCookieStorage.shared.cookies ?? []).map(\.name)
        #expect(!shared.contains(name), "the cookie of a sign-in reached the shared store")
    }

    @Test("A request of the flow follows no redirect")
    func flowFollowsNoRedirect() async throws {
        let from = try #require(URL(string: "https://abs.example/auth/openid"))
        let to = try #require(URL(string: "https://id.example/authorize"))
        let response = try #require(HTTPURLResponse(url: from, statusCode: 302, httpVersion: "HTTP/1.1",
                                                    headerFields: ["Location": to.absoluteString]))
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: from)
        func next(_ guardian: RedirectGuard) async -> URLRequest? {
            await withCheckedContinuation { done in
                guardian.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                    newRequest: URLRequest(url: to)) { done.resume(returning: $0) }
            }
        }
        let refusing = RedirectGuard.followingNone()
        #expect(await next(refusing) == nil)
        #expect(refusing.refused)
        // The instrument sees the difference: the guard of every other
        // request follows the same redirect.
        #expect(await next(RedirectGuard.following())?.url == to)
    }
}
#endif
