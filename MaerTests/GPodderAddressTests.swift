// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The user name and the device id go into the gpodder address as one path
/// segment each, percent-encoded once. A server that decodes the path once
/// (gpodder.net, Nextcloud GPodder) reads exactly the name that was typed;
/// oPodSync does not decode the path and reads the encoded form, which for
/// a name of letters and digits is the same.
struct GPodderAddressTests {
    private let base = URL(string: "https://gp.example.com")!

    private func built(_ name: String, base: URL? = nil) throws -> URL {
        try #require(GPodderClient.address(base: base ?? self.base,
                                           path: "api/2/subscriptions/\(GPodderClient.segment(name)).json"))
    }

    @Test("the user name goes into the address once encoded as one segment, also with space, umlaut, percent and slash")
    func theNameIsOneSegmentEncodedOnce() throws {
        let table: [(name: String, path: String)] = [
            ("anna", "/api/2/subscriptions/anna.json"),
            ("anna smith", "/api/2/subscriptions/anna%20smith.json"),
            ("ä", "/api/2/subscriptions/%C3%A4.json"),
            ("50%", "/api/2/subscriptions/50%25.json"),
            ("a/b", "/api/2/subscriptions/a%2Fb.json"),
            ("a@b", "/api/2/subscriptions/a@b.json"),
            ("a+b", "/api/2/subscriptions/a+b.json"),
        ]
        for (name, path) in table {
            let url = try built(name)
            let encoded = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)).percentEncodedPath
            #expect(encoded == path, "\(name): \(encoded)")
            // What a server that decodes once reads: the typed name.
            let last = try #require(encoded.split(separator: "/").last)
            #expect(String(last).removingPercentEncoding == name + ".json", "\(name): the server reads \(last)")
        }
    }

    @Test("the address keeps the path of the base and the query")
    func theBasePathAndTheQueryStand() throws {
        let url = try #require(GPodderClient.address(base: URL(string: "https://host.example/gpodder/")!,
                                                     path: "api/2/episodes/\(GPodderClient.segment("anna smith")).json",
                                                     query: [URLQueryItem(name: "since", value: "0")]))
        #expect(url.absoluteString == "https://host.example/gpodder/api/2/episodes/anna%20smith.json?since=0")
    }

    /// A path that is not encoded gives no address instead of ending the
    /// process in `percentEncodedPath`.
    @Test("an unencoded path gives no address instead of crashing")
    func anUnencodedPathGivesNoAddress() {
        #expect(GPodderClient.address(base: base, path: "api/2/subscriptions/anna smith.json") == nil)
        #expect(GPodderClient.address(base: base, path: "api/2/subscriptions/50%.json") == nil)
        #expect(GPodderClient.address(base: base, path: "api/2/subscriptions/%zz.json") == nil)
        #expect(GPodderClient.address(base: base, path: "api/2/subscriptions/50%25.json") != nil)
    }

    /// Basic auth splits at the first colon (RFC 7617): a user name with one
    /// is refused with its own sentence, before anything is sent.
    @Test("a colon in the user name is refused, in the password it is not")
    func aColonInTheUserNameIsRefused() {
        #expect(GPodderClient.basicAuthorization(user: "anna", password: "p:w")
                == "Basic \(Data("anna:p:w".utf8).base64EncodedString())")
        #expect(GPodderClient.basicAuthorization(user: "an:na", password: "pw") == nil)
        #expect(GPodderError.colonInUserName.errorDescription?.isEmpty == false)
    }

    /// Every request the client can send, against a server: the name and the
    /// device stand in each address encoded once, as one segment each.
    @Test("every request names the person and the device encoded once, whatever the names carry", .ownStores)
    @MainActor
    func everyRequestEncodesItsNamesOnce() async throws {
        let server = try await LoopbackServer.start { request in
            if request.method == "GET", request.path.contains("/episodes/") {
                return .answer(.json(#"{"actions": [], "timestamp": 1}"#))
            }
            return .answer(.json(request.method == "GET" ? "[]" : "{}"))
        }
        defer { server.stop() }
        let client = GPodderClient(config: GPodderConfig(baseURL: server.url(), username: "a/b ä 50%",
                                                         password: Secret("p"), deviceId: "mein/iPhone 1%"))
        try await client.registerDevice(caption: "c")
        _ = try await client.devices()
        try await client.login()
        _ = try await client.subscriptions()
        try await client.uploadSubscriptions(add: ["https://feeds.example/a.xml"], remove: [])
        _ = try await client.episodeActions(since: 0)
        _ = try await client.uploadEpisodeActions([["action": "play"]])
        let person = "a%2Fb%20%C3%A4%2050%25", device = "mein%2FiPhone%201%25"
        #expect(server.requests.map { "\($0.method) \($0.target)" } == [
            "POST /api/2/devices/\(person)/\(device).json",
            "GET /api/2/devices/\(person).json",
            "POST /api/2/auth/\(person)/login.json",
            "GET /api/2/subscriptions/\(person)/\(device).json",
            "POST /api/2/subscriptions/\(person)/\(device).json",
            "GET /api/2/episodes/\(person).json?since=0",
            "POST /api/2/episodes/\(person).json",
        ])
    }
}
#endif
