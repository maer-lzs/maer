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
        for text in shown(GPodderClient(config: config)) { #expect(!text.contains(value), "the password shows: \(text)") }
    }

    @Test("every request of the client takes its header from the one Basic door", .needsTheSources)
    func theRequestUsesTheBasicDoor() throws {
        let file = try #require(ProjectFileIntegrityTests.sourceFiles().first { $0.lastPathComponent == "GPodderClient.swift" })
        let text = try SourceTree.text(file)
        let request = try #require(text.range(of: "    private func request(_ path: String, method: String,"))
        let body = text[request.lowerBound...].prefix(900)
        #expect(body.contains("Self.basicAuthorization(user: config.username, password: config.password)"))
        #expect(body.contains("forHTTPHeaderField: \"Authorization\""))
    }
}
#endif
