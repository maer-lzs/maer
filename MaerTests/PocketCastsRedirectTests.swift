// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The sign-in to Pocket Casts follows no redirect, so the password never
/// travels to another place; the reads follow one only to the three hosts
/// of Pocket Casts over https, so the token stays with them.
struct PocketCastsRedirectTests {
    @Test("the reads follow a redirect only to a host of Pocket Casts over https")
    func rule() throws {
        for host in ["api.pocketcasts.com", "refresh.pocketcasts.com", "cache.pocketcasts.com"] {
            #expect(PocketCastsClient.followsTo(try #require(URL(string: "https://\(host)/x"))))
            #expect(!PocketCastsClient.followsTo(try #require(URL(string: "http://\(host)/x"))), "plain http")
        }
        #expect(!PocketCastsClient.followsTo(try #require(URL(string: "https://elsewhere.example/user/login"))))
        #expect(!PocketCastsClient.followsTo(try #require(URL(string: "https://api.pocketcasts.com.elsewhere.example/x"))))
    }

    /// One import with every request answered here. The guard each request
    /// is sent with is asked by a redirect, to a host of Pocket Casts and
    /// to another one.
    @Test("the sign-in follows no redirect, every read one to a host of Pocket Casts alone")
    func ways() async throws {
        let own = try #require(URL(string: "https://refresh.pocketcasts.com/x"))
        let foreign = try #require(URL(string: "https://elsewhere.example/x"))
        var asked: [String: [Bool]] = [:]
        let library = try await PocketCastsClient.readLibrary(email: "a@example.org", password: "pc-value-7", sending: { request, redirects in
            let path = request.url?.path ?? ""
            asked[path] = [await follows(redirects, to: own), await follows(redirects, to: foreign)]
            let answer = switch path {
            case "/user/login": #"{"token": "t"}"#
            case "/user/podcast/list": #"{"podcasts": [{"uuid": "p1", "title": "One"}]}"#
            case "/import/export_feed_urls": #"{"result": {"p1": "https://one.example.invalid/feed"}}"#
            case "/user/podcast/episodes": #"{"episodes": [{"uuid": "e1", "playingStatus": 3, "playedUpTo": 1800, "duration": 1800}]}"#
            case "/podcast/full/p1": #"{"podcast": {"title": "One", "episodes": []}}"#
            default: #"{}"#
            }
            let response = request.url.flatMap { HTTPURLResponse(url: $0, statusCode: 200, httpVersion: nil, headerFields: nil) }
            return (Data(answer.utf8), response)
        })
        #expect(library.feedURLs == ["https://one.example.invalid/feed"], "the precondition: the import went through every step")
        #expect(asked == ["/user/login": [false, false], "/user/podcast/list": [true, false], "/import/export_feed_urls": [true, false],
                          "/user/podcast/episodes": [true, false], "/podcast/full/p1": [true, false], "/user/episode": [true, false]])
    }

    /// Whether a request sent with this guard follows a redirect to `target`.
    private func follows(_ redirects: RedirectGuard, to target: URL) async -> Bool {
        let from = URL(string: "https://api.pocketcasts.com/x")!
        let response = HTTPURLResponse(url: from, statusCode: 302, httpVersion: nil, headerFields: ["Location": target.absoluteString])!
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: from)
        return await withCheckedContinuation { done in
            redirects.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                 newRequest: URLRequest(url: target)) { done.resume(returning: $0 != nil) }
        }
    }
}
#endif
