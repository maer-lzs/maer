// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A Subsonic source has its own optional API key field. Filled, offered by
/// the server and over https, the client signs in with the key alone and
/// never sends the password; empty, everything stays as it was.
@MainActor
struct SubsonicApiKeyTests {
    @Test("the key alone only where it is filled, offered and may travel; empty, the token")
    func theModeWithTheField() {
        #expect(SubsonicSignIn.keyMode(keyFilled: true, offersKeySignIn: true, transportIsSafe: true) == .apiKey)
        #expect(SubsonicSignIn.keyMode(keyFilled: true, offersKeySignIn: true, transportIsSafe: false) == .token,
                "the key went to a plain address")
        for offers in [true, false] {
            for safe in [true, false] {
                #expect(SubsonicSignIn.keyMode(keyFilled: false, offersKeySignIn: offers, transportIsSafe: safe) == .token,
                        "an empty field changed the sign-in")
            }
        }
    }

    @Test("with the field filled a refused key stands: no way back to a token made from the password")
    func aRefusedKeyStands() {
        #expect(SubsonicSignIn.decision(afterCode: 42, current: .apiKey, offersKeySignIn: true,
                                        transportIsSafe: true, keyFilled: true) == .stand)
        #expect(SubsonicSignIn.decision(afterCode: 42, current: .apiKey, offersKeySignIn: true,
                                        transportIsSafe: true) == .retry(.token), "without the field, as before")
    }

    @Test("a filled field asks the server first, then signs in with the key alone: no user, no token, never the password")
    func theFieldSignsInWithTheKeyAlone() async throws {
        let stand = try await Loopback.start(offersKey: true, key: "schluessel-7")
        defer { stand.stop() }
        let path = SubsonicSignInTests.freshPath()
        let base = "http://127.0.0.1:\(stand.port)\(path)"
        let server = SubsonicSignInTests.loopbackKey(stand, path)
        defer { SubsonicKeyChoiceTests.forget(server) }
        let trusts: @Sendable (URL) -> Bool = { _ in true }
        let client = try #require(SubsonicClient(serverURL: base, username: "hoerer", password: "geheim-42",
                                                 apiKey: "schluessel-7", keyTransportIsSafe: trusts))
        try await client.ping()
        let seen = stand.requests
        #expect(seen.first?.endpoint == "getOpenSubsonicExtensions", "the server was not asked first: \(seen.map(\.endpoint))")
        #expect(seen.contains { $0.names.contains("apiKey") }, "the key did not travel")
        #expect(seen.allSatisfy { Set($0.names).isDisjoint(with: ["u", "t", "s", "p"]) },
                "a request carried the user or a token: \(seen.map(\.names))")
    }

    @Test("the step of the update: where the key was chosen, the password field's value goes to the key field, once")
    func theUpdateMovesTheKey() {
        let chosen = SubsonicSignIn.moved(keyChosen: true, password: "feldwert-9", key: nil)
        #expect(chosen.key == "feldwert-9" && chosen.password == nil, "\(chosen)")
        let token = SubsonicSignIn.moved(keyChosen: false, password: "geheim", key: nil)
        #expect(token.password == "geheim" && token.key == nil, "a token server lost its password")
        let done = SubsonicSignIn.moved(keyChosen: true, password: "other", key: "already")
        #expect(done.key == "already" && done.password == "other", "a key typed already was replaced")
    }

    @Test("the form has the field and no switch, the key lies in the keychain without sync and follows the password", .needsTheSources)
    func theFormAndTheStore() throws {
        let form = try FetchAnswerTests.squeezedSource("Sources/Views/SubsonicSourceView.swift")
        #expect(form.contains("id: \"subsonic-api-key\""), "the form has no key field")
        #expect(!form.contains("Sign in with an API key"), "the switch of the password field as key is still there")
        #expect(form.contains("SubsonicProvider.apiKeyAfterAddress("), "the key does not follow the password at a switch")
        let keys = try FetchAnswerTests.squeezedSource("Sources/Networking/KeychainStore.swift")
        #expect(keys.contains("KeychainStore.save(value, forKey: KeychainKey.subsonicApiKey)"),
                "the key is not stored like the password")
        let provider = try FetchAnswerTests.squeezedSource("Sources/Providers/SubsonicProvider.swift")
        #expect(provider.contains("apiKey: AppStorageKeys.subsonicStoredApiKey"), "the stored client does not get the key")
        let app = try FetchAnswerTests.squeezedSource("Sources/MaerApp.swift")
        #expect(app.contains("SubsonicApiKeyMove.run()"), "the step of the update does not run at the start")
    }
}
#endif
