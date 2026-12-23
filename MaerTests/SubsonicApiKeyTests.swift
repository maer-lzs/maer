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
@Suite(.ownStores)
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

    @Test("a stored key signs in with the stored client, and goes with its server when the address becomes another one")
    func theFormAndTheStore() throws {
        AppStorageKeys.subsonicServerURLValue = "https://a.example/sub"
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        #expect(AppStorageKeys.setSubsonicPassword("geheim-42") && AppStorageKeys.setSubsonicApiKey("schluessel-7"))
        #expect(AppStorageKeys.subsonicStoredPassword?.reveal() == "geheim-42", "the key took the place of the password")
        SubsonicClient.noteKeyOffered(server: "a.example/sub")
        let signed = try #require(SubsonicProvider.storedClient()).mediaURL("stream", ["id": "x"])
        #expect(SubsonicSignInTests.value("apiKey", in: signed) == "schluessel-7", "the stored client does not get the key")

        #expect(SubsonicProvider.apiKeyAfterAddress("https://a.example/sub", typed: "schluessel-7") == "schluessel-7")
        #expect(AppStorageKeys.subsonicStoredApiKey?.reveal() == "schluessel-7", "the same address forgot the key")
        #expect(SubsonicProvider.apiKeyAfterAddress("https://b.example/sub", typed: "schluessel-7") == "",
                "the key of one server stands in the field of the next")
        #expect(AppStorageKeys.subsonicStoredApiKey == nil, "the key of the server before stays on the device")
    }

    @Test("the start moves a key kept as the password to its own place, once, and waits while the keychain is locked")
    func theStepOfTheUpdateRunsOnce() throws {
        let keychain = try #require(OwnStores.current).keychain
        AppStorageKeys.subsonicServerURLValue = "https://a.example/sub"
        SubsonicClient.persistSignIn(.apiKey, server: "a.example/sub")
        #expect(AppStorageKeys.setSubsonicPassword("feldwert-9"))
        keychain.lock()
        SubsonicApiKeyMove.run()
        keychain.lock(false)
        #expect(AppStorageKeys.subsonicStoredPassword?.reveal() == "feldwert-9" && AppStorageKeys.subsonicStoredApiKey == nil)
        SubsonicApiKeyMove.run()
        #expect(AppStorageKeys.subsonicStoredApiKey?.reveal() == "feldwert-9", "a start before the first unlock used the step up")
        #expect(AppStorageKeys.subsonicStoredPassword?.reveal() ?? "" == "", "the key still stands in the password field")
        #expect(AppStorageKeys.setSubsonicPassword("geheim-42") && AppStorageKeys.setSubsonicApiKey(""))
        SubsonicApiKeyMove.run()
        #expect(AppStorageKeys.subsonicStoredPassword?.reveal() == "geheim-42", "the step ran a second time")
    }
}
#endif
