// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The gpodder password is held as `Secret`: describing, dumping or
/// reflecting the configuration or the client shows no value. It comes out
/// only at its door, the `Basic` header of every request, and in the field
/// of the settings the person edits.
struct GPodderSecretTests {
    private let value = "gp-value-7"

    private var config: GPodderConfig {
        GPodderConfig(baseURL: URL(string: "https://gpodder.example.test")!, username: "anna",
                      password: "gp-value-7", deviceId: "maer-dev1")
    }

    /// Every way a value is turned into text without asking for it.
    private func shown(_ subject: Any) -> [String] {
        var dumped = ""
        dump(subject, to: &dumped)
        let children = Mirror(reflecting: subject).children.map { String(describing: $0.value) }
        return [String(describing: subject), String(reflecting: subject), dumped] + children
    }

    @Test("a gpodder configuration shows its password neither described, nor dumped, nor reflected")
    func aConfigurationHidesItsPassword() {
        for text in shown(config) { #expect(!text.contains(value), "the password shows: \(text)") }
        let all = shown(config).joined()
        #expect(all.contains("anna") && all.contains("gpodder.example.test") && all.contains("maer-dev1"),
                "name, address and device still show")
    }

    @Test("a gpodder client shows its password neither described, nor dumped, nor reflected")
    func aClientHidesItsPassword() {
        let texts = shown(GPodderClient(config: config))
        for text in texts { #expect(!text.contains(value), "the password shows: \(text)") }
        #expect(texts.contains { $0.contains("anna") }, "no text reaches the configuration, so none could show the password")
    }

    /// Each request the client knows, asked of a server that wants to see
    /// who asks.
    enum Ask: String, CaseIterable, Sendable {
        case registerDevice, devices, login, subscriptions, uploadSubscriptions, episodeActions, uploadEpisodeActions
    }

    private func ask(_ ask: Ask, of client: GPodderClient) async throws {
        switch ask {
        case .registerDevice: try await client.registerDevice(caption: "Phone")
        case .devices: _ = try await client.devices()
        case .login: try await client.login()
        case .subscriptions: _ = try await client.subscriptions()
        case .uploadSubscriptions: try await client.uploadSubscriptions(add: ["https://a.example/feed"], remove: [])
        case .episodeActions: _ = try await client.episodeActions(since: 0)
        case .uploadEpisodeActions: try await client.uploadEpisodeActions([["action": "play"]])
        }
    }

    @Test("every request of the client carries name and password in one Basic header; a name with a colon asks nothing",
          arguments: Ask.allCases)
    func everyRequestCarriesTheBasicHeader(_ asked: Ask) async throws {
        let server = try await LoopbackServer.start { request in
            if request.path.contains("/episodes/"), request.method == "GET" {
                return .answer(.json(#"{"actions": [], "timestamp": 7}"#))
            }
            return .answer(.json(request.path.contains("/episodes/") ? #"{"timestamp": 7}"# : "[]"))
        }
        defer { server.stop() }
        let config = GPodderConfig(baseURL: server.url(), username: "anna", password: "gp-value-7", deviceId: "maer-dev1")
        try await ask(asked, of: GPodderClient(config: config))
        #expect(server.requests.map { $0.values("Authorization") } == [["Basic YW5uYTpncC12YWx1ZS03"]],
                "one request with the name and the password of the configuration")

        let colon = GPodderConfig(baseURL: server.url(), username: "an:na", password: "gp-value-7", deviceId: "maer-dev1")
        await #expect(throws: GPodderError.self) { try await ask(asked, of: GPodderClient(config: colon)) }
        #expect(server.requests.count == 1, "a name with a colon was sent")
    }
}
#endif
