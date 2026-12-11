// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Security
import Testing
@testable import Maer

/// The secret of the sign-in forms of Subsonic, Jellyfin and gPodder at one
/// place: what the field shows, and the sentence of a secret the keychain
/// did not take, for every key the form writes.
@Suite(.serialized)
struct FormSecretTests {
    static let forms = ["Sources/Views/SubsonicSourceView.swift",
                        "Sources/Views/JellyfinSourceView.swift",
                        "Sources/Views/GPodderSettingsView.swift"]

    @Test("no form keeps its own way to the stored secret or to the keychain's sentence", .needsTheSources)
    func theFormsAskTheOnePlace() throws {
        var ownField: [String] = []
        var ownSentence: [String] = []
        for form in Self.forms {
            let text = SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent(form)))
            if text.contains("StoredPassword?.reveal()") { ownField.append(form) }
            if text.contains("KeychainStore.notStoredSentence(") { ownSentence.append(form) }
        }
        #expect(ownField.isEmpty, "a form takes the stored secret out by itself: \(ownField)")
        #expect(ownSentence.isEmpty, "a form asks the keychain's sentence by itself: \(ownSentence)")
    }

    /// The API key's own record, put back afterwards.
    private func keepingTheKey(_ body: () -> Void) {
        let before = AppStorageKeys.subsonicStoredApiKey?.reveal()
        body()
        if let before { KeychainStore.save(before, forKey: KeychainKey.subsonicApiKey) }
        else { KeychainStore.delete(forKey: KeychainKey.subsonicApiKey) }
    }

    @Test("an API key the keychain refuses is said on the Subsonic form")
    func aRefusedKeyIsSaid() {
        keepingTheKey {
            KeychainStore.save("key", forKey: KeychainKey.subsonicApiKey, adding: { _ in errSecInteractionNotAllowed })
            #expect(FormSecret.subsonic.notStoredSentence == ErrorSentence.notStored(status: errSecInteractionNotAllowed),
                    "a refused API key was silent")
        }
    }

    @Test("the sentence of a refused API key goes once a later write of it holds")
    func aLaterWriteEndsTheSentence() {
        keepingTheKey {
            KeychainStore.save("key", forKey: KeychainKey.subsonicApiKey, adding: { _ in errSecInteractionNotAllowed })
            #expect(FormSecret.subsonic.notStoredSentence != nil, "the precondition: the refused key is said")
            AppStorageKeys.setSubsonicApiKey("key")
            #expect(FormSecret.subsonic.notStoredSentence == nil, "a write that holds left the sentence")
        }
    }

    @Test("an empty API key field says nothing")
    func anEmptyKeyFieldSaysNothing() {
        keepingTheKey {
            KeychainStore.save("key", forKey: KeychainKey.subsonicApiKey, adding: { _ in errSecInteractionNotAllowed })
            AppStorageKeys.setSubsonicApiKey("")
            #expect(FormSecret.subsonic.notStoredSentence == nil, "an empty key field said the sentence")
        }
    }

    @Test("the keys of each form: Subsonic password and API key, Jellyfin password and token, gPodder the password")
    func theKeysOfEachForm() {
        #expect(FormSecret.jellyfin.keys == [KeychainKey.jellyfinPassword, KeychainKey.jellyfinToken])
        #expect(FormSecret.gpodder.keys == [KeychainKey.gpodderPassword])
    }
}
#endif
