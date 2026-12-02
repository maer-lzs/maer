// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The Subsonic password is held as `Secret`: describing, dumping or
/// reflecting the client shows no value. It comes out only where a
/// request is built (the token or the key) and in the field of the
/// settings the person edits.
struct SubsonicSecretTests {
    private let value = "sub-value-7"

    /// Every way a value is turned into text without asking for it.
    private func shown(_ subject: Any) -> [String] {
        var dumped = ""
        dump(subject, to: &dumped)
        let children = Mirror(reflecting: subject).children.map { String(describing: $0.value) }
        return [String(describing: subject), String(reflecting: subject), dumped] + children
    }

    @Test("a Subsonic client shows its password neither described, nor dumped, nor reflected")
    func aClientHidesItsPassword() throws {
        let client = try #require(SubsonicClient(serverURL: "https://music.example.test/sub", username: "hoerer",
                                                 password: "sub-value-7"))
        for text in shown(client) { #expect(!text.contains(value), "the password shows: \(text)") }
        let all = shown(client).joined()
        #expect(all.contains("hoerer") && all.contains("music.example.test"), "name and address still show")
    }
}
#endif
