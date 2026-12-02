// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The PodcastIndex secret is held as `Secret`: describing, dumping or
/// reflecting the directory shows no value. It comes out only in the
/// signature of a request (a hash, never the value) and in the field of
/// the settings the person edits.
struct PodcastIndexSecretTests {
    /// Every way a value is turned into text without asking for it.
    private func shown(_ subject: Any) -> [String] {
        var dumped = ""
        dump(subject, to: &dumped)
        let children = Mirror(reflecting: subject).children.map { String(describing: $0.value) }
        return [String(describing: subject), String(reflecting: subject), dumped] + children
    }

    @Test("a PodcastIndex directory shows its secret neither described, nor dumped, nor reflected; the key still shows")
    func aDirectoryHidesItsSecret() {
        let directory = PodcastIndexDirectory(key: "pi-key-7", secret: "pi-sec-7")
        for text in shown(directory) { #expect(!text.contains("pi-sec-7"), "the secret shows: \(text)") }
        #expect(shown(directory).joined().contains("pi-key-7"), "the public key still shows")
    }
}
#endif
