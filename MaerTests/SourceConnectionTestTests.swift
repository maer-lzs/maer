// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The connection test of a source form: a working stored address is
/// remembered, a failure is said and remembers nothing.
@MainActor
struct SourceConnectionTestTests {
    @Test("a working test says Connected and remembers the stored address")
    func aWorkingTest() async throws {
        let suite = "source-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let answer = await SourceConnectionTest.run(service: .gpodder, storedAddress: "https://stored.example",
                                                    fieldAddress: "", defaults: defaults) { nil }
        #expect(answer.message == String(localized: "Connected."))
        #expect(!answer.isError)
        #expect(KnownServers.all(defaults: defaults).map(\.url) == ["https://stored.example"])
    }

    @Test("a failed test says its failure and remembers nothing")
    func aFailedTest() async throws {
        let suite = "source-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let answer = await SourceConnectionTest.run(service: .subsonic, storedAddress: "https://stored.example",
                                                    fieldAddress: "", defaults: defaults) { "x" }
        #expect(answer.message == "x")
        #expect(answer.isError)
        #expect(KnownServers.all(defaults: defaults).isEmpty)
    }
}
#endif
