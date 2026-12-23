// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The question before the subscriptions of this device are removed for the
/// server's list stands in the middle, names what goes, and its red button
/// says what it does.
struct GPodderRemoveQuestionTests {
    @Test("Fence: the removal question is an alert with Cancel and a red Remove, its title without Continue", .needsTheSources)
    func theQuestionIsAnAlert() throws {
        let view = try FetchAnswerTests.squeezedSource("Sources/Views/GPodderConflictResolutionView.swift")
        #expect(view.contains(".alert(Text(\"\\(asking?.removed ?? 0) subscriptions on this device will be removed.\")"),
                "the question is not an alert with the count")
        #expect(!view.contains(".confirmationDialog("), "the question still stands at the bottom")
        #expect(!view.contains("will be removed. Continue?"), "the title still asks Continue")
        #expect(view.contains("Button(\"Remove\", role: .destructive)"), "the red button does not say Remove")
        #expect(view.contains(".accessibilityIdentifier(\"gpodder-conflict-confirm\")"), "the button lost its identifier")
    }
}

/// The line under the Subsonic API key field says what the key does at this
/// address: offered, needs https, signs in alone, or not offered.
struct SubsonicKeyNoteTests {
    static func note(filled: Bool, travels: Bool = true, offered: Bool = false, known: Bool = false,
                     inPlay: Bool = false, withKey: Bool = false) -> SubsonicKeyNote? {
        SubsonicKeyNote.below(keyFilled: filled, keyMayTravel: travels, offered: offered, offerKnown: known,
                              keyInPlay: inPlay, signedInWithKey: withKey)
    }

    @Test("signed in with the key over https: the line says the password is not sent")
    func signedInWithTheKey() {
        #expect(Self.note(filled: true, offered: true, known: true, inPlay: true, withKey: true) == .signedInWithKey)
    }

    @Test("filled over https, the server asked and offers no key: the line says the password signs in")
    func notOffered() {
        #expect(Self.note(filled: true, offered: false, known: true) == .notOffered)
    }

    @Test("what stays: offered with an empty field, plain http with a key in play, and nothing before the server was asked")
    func whatStays() {
        #expect(Self.note(filled: false, offered: true, known: true, inPlay: true) == .offered)
        #expect(Self.note(filled: true, travels: false) == .needsEncryption)
        #expect(Self.note(filled: false, travels: false, inPlay: true) == .needsEncryption)
        #expect(Self.note(filled: false, travels: false) == nil)
        #expect(Self.note(filled: true, offered: false, known: false) == nil, "an unasked server is said to refuse the key")
        #expect(Self.note(filled: false) == nil)
    }

    @Test("the form takes its line from what this server answered: unasked, refused, offered and signed in with the key")
    func theFormAsksTheRule() {
        let address = "https://\(UUID().uuidString.lowercased()).example/music"
        guard let url = URL(string: address) else { Issue.record("no address"); return }
        let server = SubsonicClient.serverKey(for: url)
        defer { SubsonicClient.forgetKeyChoice(server: server) }
        #expect(SubsonicSourceView.keyNote(address: address, keyFilled: true) == nil, "an unasked server is said to refuse the key")
        SubsonicClient.noteKeyNotOffered(server: server)
        #expect(SubsonicSourceView.keyNote(address: address, keyFilled: true) == .notOffered)
        SubsonicClient.noteKeyOffered(server: server)
        #expect(SubsonicSourceView.keyNote(address: address, keyFilled: false) == .offered)
        SubsonicClient.persistSignIn(.apiKey, server: server)
        #expect(SubsonicSourceView.keyNote(address: address, keyFilled: true) == .signedInWithKey)
        #expect(SubsonicSourceView.keyNote(address: "", keyFilled: true) == nil)
    }
}

/// Committing a public plain address in a source's field asks the question
/// right there; a refused request says why in its own sentence.
struct CleartextCommitTests {
    private func defaults() -> UserDefaults {
        let suite = "cleartext-commit-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suite)!
        store.removePersistentDomain(forName: suite)
        return store
    }

    @Test("committing a public http address without the consent asks; after the consent it asks no more")
    func aPublicPlainAddressAsks() {
        let store = defaults()
        #expect(CleartextConsent.asksOnCommit("http://music.example.com", defaults: store))
        CleartextConsent.give("http://music.example.com", defaults: store)
        #expect(!CleartextConsent.asksOnCommit("http://music.example.com", defaults: store), "the same address asks again")
    }

    @Test("what stays: a home address, a mesh address, https and an empty field never ask")
    func theOthersDoNotAsk() {
        let store = defaults()
        for address in ["http://192.168.1.20:4533", "http://100.64.0.7:13378", "https://music.example.com", ""] {
            #expect(!CleartextConsent.asksOnCommit(address, defaults: store), "\(address) asks")
        }
    }
}
#endif
