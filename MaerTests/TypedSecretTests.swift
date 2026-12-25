// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A secret the page filled in stays with the account it is of. One the
/// person typed goes to the server they sign in to, also when it is the same
/// word: a server that moved to a new name still takes the password it had.
@MainActor
@Suite(.ownStores)
struct TypedSecretTests {
    nonisolated enum Page: CaseIterable, Sendable { case jellyfin, subsonic, subsonicKey, gpodder }
    /// What the person changed beside the secret.
    nonisolated enum Change: CaseIterable, Sendable {
        case address, user, withoutEncryption
        var address: String {
            switch self {
            case .address: "https://www.one.example"
            case .user: "https://one.example"
            case .withoutEncryption: "http://one.example"
            }
        }
        var user: String { self == .user ? "ben" : "anna" }
    }

    private static func signedIn(_ page: Page) {
        switch page {
        case .jellyfin:
            AppStorageKeys.jellyfinServerURLValue = "https://one.example"
            AppStorageKeys.jellyfinUsernameValue = "anna"
            AppStorageKeys.setJellyfinPassword("same-word")
        case .subsonic, .subsonicKey:
            AppStorageKeys.subsonicServerURLValue = "https://one.example"
            AppStorageKeys.subsonicUsernameValue = "anna"
            if page == .subsonic { AppStorageKeys.setSubsonicPassword("same-word") } else { AppStorageKeys.setSubsonicApiKey("same-word") }
        case .gpodder:
            AppStorageKeys.gpodderServerURLValue = "https://one.example"
            AppStorageKeys.gpodderUsernameValue = "anna"
            AppStorageKeys.setGpodderPassword("same-word")
        }
    }

    /// The save of the page with the stored word in its field; what stays.
    private static func save(_ page: Page, _ change: Change, typed: Bool) -> String {
        switch page {
        case .jellyfin:
            JellyfinSourceView.keep(serverURL: change.address, username: change.user, password: "same-word", passwordTyped: typed)
        case .subsonic:
            SubsonicSourceView.storeAddress(serverURL: change.address, username: change.user, password: "same-word", passwordTyped: typed).password
        case .subsonicKey:
            SubsonicSourceView.storeAddress(serverURL: change.address, username: change.user, password: "",
                                            apiKey: "same-word", apiKeyTyped: typed).apiKey
        case .gpodder:
            GPodderSettingsView.keep(serverURL: change.address, username: change.user, password: "same-word", passwordTyped: typed).password
        }
    }

    @Test("the word the page filled in goes to no other account; the same word typed counts at the first try", arguments: Page.allCases, Change.allCases)
    func typedOrFilledIn(page: Page, change: Change) {
        Self.signedIn(page)
        #expect(Self.save(page, change, typed: false).isEmpty, "a word only filled in went to another account")
        Self.signedIn(page)
        #expect(Self.save(page, change, typed: true) == "same-word", "the person has to type it twice")
        if page == .jellyfin { #expect(AppStorageKeys.jellyfinStoredPassword == "same-word") }
        if page == .gpodder { #expect(AppStorageKeys.gpodderStoredPassword == "same-word") }
    }

    @Test("a field knows what was typed: filled in is not, the same word again is, and what is stored is filled in from then on")
    func theField() {
        var field = SecretField("same-word")
        field.typing = "same-word"
        #expect(!field.isTyped, "a field that only lost the focus counts as typed")
        field.typing = ""
        field.typing = "same-word"
        #expect(field.isTyped && field.text == "same-word")
        // The keychain did not take it: it is still the person's word.
        field.settle("same-word", stored: "", saysWhy: true)
        #expect(field.isTyped && !field.wasLeft)
        field.settle("same-word", stored: "same-word", saysWhy: true)
        #expect(!field.isTyped && !field.wasLeft, "a stored word goes along with the next address")
        field.fill("other")
        #expect(!field.isTyped && field.text == "other")
    }

    @Test("a field the page emptied says why until the person types, and only when nothing else says it")
    func anEmptiedFieldSaysWhy() {
        var field = SecretField("same-word")
        field.settle("", stored: "", saysWhy: true)
        #expect(field.wasLeft && field.text.isEmpty)
        field.typing = "s"
        #expect(!field.wasLeft)
        var dropped = SecretField("same-word"), empty = SecretField("")
        dropped.settle("", stored: "", saysWhy: false)
        empty.settle("", stored: "", saysWhy: true)
        #expect(!dropped.wasLeft && !empty.wasLeft, "a field that held nothing says something went")
    }
}
#endif
