// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A new API key is a draft like a new password: leaving stores none of
/// it, and the button signs in with what the form holds.
struct ApiKeyDraftTests {
    private func leaves(key: String) -> Bool {
        SourcePageWrite.savesOnLeaving(addressField: "https://music.example.org", userField: "hoerer",
                                       keyField: key,
                                       storedAddress: "https://music.example.org", storedUser: "hoerer",
                                       storedKey: "alt")
    }

    @Test("a new key: a draft, leaving stores nothing")
    func aNewKeyIsADraft() {
        #expect(!leaves(key: "neu"))
    }

    @Test("the stored key or an empty field: no draft")
    func theStoredKeyIsNone() {
        #expect(leaves(key: "alt"))
        #expect(leaves(key: ""))
    }
}
/// A LibriVox book offers the libraries of a signed-in audiobook server;
/// without one nothing is asked and no failure is said.
struct LibriVoxTargetsTests {
    private let books = ABSLibrary(id: "b", name: "Books", mediaType: "book")
    private let shows = ABSLibrary(id: "p", name: "Podcasts", mediaType: "podcast")

    @Test("no signed-in server: no target and no failure, whatever came back")
    func noServer() {
        #expect(LibriVoxTargets.of(serverAvailable: false, fetched: nil)?.isEmpty == true)
        #expect(LibriVoxTargets.of(serverAvailable: false, fetched: [books])?.isEmpty == true)
    }

    @Test("a signed-in server that did not answer: a failure, not none")
    func noAnswer() {
        #expect(LibriVoxTargets.of(serverAvailable: true, fetched: nil) == nil)
    }

    @Test("a signed-in server's answer: its book libraries")
    func anAnswer() {
        #expect(LibriVoxTargets.of(serverAvailable: true, fetched: [books, shows])?.map(\.id) == ["b"])
    }
}
#endif
