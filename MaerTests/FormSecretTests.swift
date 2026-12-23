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
@Suite(.ownStores)
struct FormSecretTests {
    static let forms = ["Sources/Views/SubsonicSourceView.swift",
                        "Sources/Views/JellyfinSourceView.swift",
                        "Sources/Views/GPodderSettingsView.swift"]

    /// A key the keychain refused, as a locked device leaves it.
    private func refuseTheKey() {
        KeychainStore.save("key", forKey: KeychainKey.subsonicApiKey, adding: { _ in errSecInteractionNotAllowed })
    }

    @Test("an API key the keychain refuses is said on the Subsonic form")
    func aRefusedKeyIsSaid() {
        refuseTheKey()
        #expect(FormSecret.subsonic.notStoredSentence == ErrorSentence.notStored(status: errSecInteractionNotAllowed),
                "a refused API key was silent")
    }

    @Test("the sentence of a refused API key goes once a later write of it holds")
    func aLaterWriteEndsTheSentence() {
        refuseTheKey()
        #expect(FormSecret.subsonic.notStoredSentence != nil, "the precondition: the refused key is said")
        AppStorageKeys.setSubsonicApiKey("key")
        #expect(FormSecret.subsonic.notStoredSentence == nil, "a write that holds left the sentence")
    }

    @Test("an empty API key field says nothing")
    func anEmptyKeyFieldSaysNothing() {
        refuseTheKey()
        AppStorageKeys.setSubsonicApiKey("")
        #expect(FormSecret.subsonic.notStoredSentence == nil, "an empty key field said the sentence")
    }

    @Test("the keys of each form: Subsonic password and API key, Jellyfin password and token, gPodder the password")
    func theKeysOfEachForm() {
        #expect(FormSecret.jellyfin.keys == [KeychainKey.jellyfinPassword, KeychainKey.jellyfinToken])
        #expect(FormSecret.gpodder.keys == [KeychainKey.gpodderPassword])
    }
}
#endif
