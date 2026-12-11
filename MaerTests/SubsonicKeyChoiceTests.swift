// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import UIKit
@testable import Maer

/// The key sign-in of a Subsonic server is the person's choice: a refused
/// token with a key offer asks, the key travels only after the switch in
/// the form, and the choice is kept per server with its port.
@MainActor
struct SubsonicKeyChoiceTests {
    static func fresh() -> String { "keychoice-\(UUID().uuidString.lowercased()).test" }

    static func forget(_ servers: String...) {
        for server in servers {
            AppStorageKeys.set(nil, for: "subsonicSignIn.\(server)")
            AppStorageKeys.set(nil, for: "subsonicKeyOffered.\(server)")
        }
    }

    static func firstName(_ address: String, key: Secret? = nil) -> String? {
        let client = SubsonicClient(serverURL: address, username: "hoerer", password: "geheim-42", apiKey: key)
        return SubsonicSignInTests.names(client?.mediaURL("stream", ["id": "x"])).first
    }

    static func decide(_ code: Int, _ mode: SubsonicSignIn.Mode, offers: Bool, safe: Bool) -> SubsonicSignIn.Decision {
        SubsonicSignIn.decision(afterCode: code, current: mode, offersKeySignIn: offers, transportIsSafe: safe)
    }

    @Test("a refused token with a key offer asks the person: nothing stored, no second request")
    func aRefusedTokenAsksThePerson() async throws {
        #expect(Self.decide(41, .token, offers: true, safe: true) == .offerKey)
        let stand = try await Loopback.start(offersKey: true, key: "geheim-42")
        defer { stand.stop() }
        let path = SubsonicSignInTests.freshPath()
        let base = "http://127.0.0.1:\(stand.port)\(path)"
        let server = SubsonicSignInTests.loopbackKey(stand, path)
        defer { Self.forget(server) }
        let trusts: @Sendable (URL) -> Bool = { _ in true }
        let client = try #require(SubsonicClient(serverURL: base, username: "hoerer", password: "geheim-42",
                                                 keyTransportIsSafe: trusts))
        var caught: SubsonicClient.SubsonicError?
        do { try await client.ping() } catch let error as SubsonicClient.SubsonicError { caught = error }
        #expect(caught == .keySignInOffered, "\(String(describing: caught))")
        #expect(stand.requests.map(\.endpoint) == ["ping", "getOpenSubsonicExtensions"])
        #expect(!stand.requests.contains { $0.names.contains("apiKey") }, "kein Schluessel ohne den Schalter")
        #expect(SubsonicClient.negotiatedSignIn(server: server) == nil, "keine Art gespeichert")
        #expect(SubsonicClient.keyOffered(server: server), "das Angebot ist gemerkt, fuer den Schalter")
    }

    @Test("the key travels only from the filled field at a server that offered it; empty, the token")
    func theKeyTravelsOnlyAfterTheSwitch() {
        let host = Self.fresh()
        let address = "https://\(host)/sub"
        defer { Self.forget("\(host)/sub") }
        SubsonicClient.noteKeyOffered(server: "\(host)/sub")
        #expect(Self.firstName(address) == "u", "ohne Feld der Token")
        let on = SubsonicClient(serverURL: address, username: "hoerer", password: "geheim-42", apiKey: "schluessel-7")?
            .mediaURL("stream", ["id": "x"])
        #expect(SubsonicSignInTests.names(on).prefix(1) == ["apiKey"])
        #expect(Set(SubsonicSignInTests.names(on)).isDisjoint(with: ["u", "t", "s", "p"]))
        #expect(Self.firstName(address, key: "") == "u", "ein leeres Feld wieder der Token")
    }

    @Test("the choice is kept per server with its port")
    func theSwitchStaysPerServerWithPort() throws {
        func key(_ address: String) throws -> String { SubsonicClient.serverKey(for: try #require(URL(string: address))) }
        let host = Self.fresh()
        #expect(try key("https://\(host):4533/x") == "\(host):4533/x")
        #expect(try key("https://\(host):443/x") == "\(host)/x", "der eigene Standardport faellt weg")
        #expect(try key("http://\(host):80/x") == "\(host)/x")
        #expect(try key("https://\(host):80/x") == "\(host):80/x", "ein fremder Standard bleibt")
        defer { Self.forget("\(host):4533/x", "\(host):4534/x") }
        SubsonicClient.noteKeyOffered(server: "\(host):4533/x")
        #expect(Self.firstName("https://\(host):4533/x", key: "schluessel-7") == "apiKey")
        #expect(Self.firstName("https://\(host):4534/x", key: "schluessel-7") == "u", "das Angebot gilt nicht am anderen Port")
    }

    @Test("a plain address never carries the key, field or old choice")
    func aPlainAddressNeverCarriesTheKey() {
        #expect(Self.decide(41, .token, offers: true, safe: false) == .needsEncryption)
        let host = Self.fresh()
        // With the consent: without it a plain public address gets no address at all.
        CleartextConsent.give("http://\(host)/sub")
        defer { Self.forget("\(host)/sub"); CleartextConsent.forget("http://\(host)/sub") }
        SubsonicClient.noteKeyOffered(server: "\(host)/sub")
        SubsonicClient.persistSignIn(.apiKey, server: "\(host)/sub")
        #expect(Self.firstName("http://\(host)/sub") == "u", "ueber http der Token")
        #expect(Self.firstName("http://\(host)/sub", key: "schluessel-7") == "u", "ueber http der Token, auch mit Feld")
    }

    @Test("42 in the key mode goes back to the token, as before")
    func fortyTwoGoesBackToTheToken() {
        #expect(Self.decide(42, .apiKey, offers: true, safe: true) == .retry(.token))
        #expect(Self.decide(42, .apiKey, offers: false, safe: false) == .retry(.token))
    }

    @Test("the sentence of the offer, and the form says it while the key field is empty", .needsTheSources)
    func theSentenceIsSaid() throws {
        let words = "This server signs in with an API key from its settings, not with the account password."
        let sentence = SubsonicClient.SubsonicError.keySignInOffered.errorDescription
        #expect(sentence == String(localized: String.LocalizationValue(words)))
        #expect(sentence?.isEmpty == false)
        #expect(sentence != SubsonicClient.SubsonicError.keySignInNeedsEncryption.errorDescription)
        let host = Self.fresh()
        defer { Self.forget("\(host)/sub") }
        #expect(!SubsonicSourceView.keyOfferShown(address: "https://\(host)/sub", keyFilled: false), "ohne Angebot kein Satz")
        AppStorageKeys.set("1", for: "subsonicKeyOffered.\(host)/sub")
        #expect(SubsonicSourceView.keyOfferShown(address: "https://\(host)/sub", keyFilled: false), "nach dem Angebot der Satz")
        #expect(!SubsonicSourceView.keyOfferShown(address: "https://\(host)/sub", keyFilled: true), "mit Feld kein Satz mehr")
        let form = try FetchAnswerTests.squeezedSource("Sources/Views/SubsonicSourceView.swift")
        #expect(form.contains("if let note = Self.keyNote(address: serverURL, keyFilled: !apiKey.isEmpty) { Section { Text(Self.sentence(of: note))"),
                "the form says no line under its condition")
        #expect(form.contains("case .offered: SubsonicClient.SubsonicError.keySignInOffered.errorDescription"),
                "the offer does not say its sentence")
    }

    @Test("no automatic way from 41 to the key: only the person's own field brings it", .needsTheSources)
    func noAutomaticKeyRetry() throws {
        for code in [10, 30, 40, 41, 42, 43, 44, 70] {
            for mode in [SubsonicSignIn.Mode.token, .apiKey] {
                for offers in [true, false] {
                    for safe in [true, false] {
                        #expect(Self.decide(code, mode, offers: offers, safe: safe) != .retry(.apiKey),
                                "\(code) \(mode) \(offers) \(safe)")
                    }
                }
            }
        }
        let client = try FetchAnswerTests.squeezedSource("Sources/Networking/SubsonicClient.swift")
        let rule = try FetchAnswerTests.squeezedSource("Sources/Models/SubsonicSignIn.swift")
        #expect(!client.contains("persistSignIn(.apiKey"), "der Client speichert den Schluessel nie selbst")
        #expect(!rule.contains(".retry(.apiKey)"), "die Regel wiederholt nie mit dem Schluessel")
        let form = try FetchAnswerTests.squeezedSource("Sources/Views/SubsonicSourceView.swift")
        #expect(!form.contains("persistSignIn("), "das Formular speichert keine Art mehr")
        #expect(form.contains("CredentialField.secret(\"API key\", text: $apiKey, id: \"subsonic-api-key\", kind: .key)"),
                "das Feld der Person ist der eine Weg")
    }

    @Test("an old choice under the key without a port stays at the default port")
    func anOldChoiceAtTheDefaultPortStays() {
        let host = Self.fresh()
        defer { Self.forget("\(host)/sub") }
        SubsonicClient.persistSignIn(.apiKey, server: "\(host)/sub")
        #expect(Self.firstName("https://\(host)/sub") == "apiKey")
        #expect(Self.firstName("https://\(host):443/sub") == "apiKey", "der Standardport ist derselbe Schluessel")
        #expect(Self.firstName("https://\(host):8443/sub") == "u", "ein anderer Port fragt neu")
    }

    @Test("a key or token is no password: iOS offers it nothing; a password keeps its type")
    func aKeyIsNoPassword() {
        #expect(CredentialField.contentType(kind: .key, new: false) == nil,
                "iOS read the key below the password as its repetition and offered a strong password for both")
        #expect(CredentialField.contentType(kind: .password, new: false) == .password)
        #expect(CredentialField.contentType(kind: .password, new: true) == .newPassword)
    }

    @Test("Fence: every secret field titled key, token or secret is of the kind key", .needsTheSources)
    func everyKeyFieldIsOfTheKindKey() throws {
        let call = try NSRegularExpression(pattern: #"CredentialField\.secret\("([^"]*)"[^)]*\)"#)
        var offenders: [String] = []
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let code = FetchAnswerTests.squeezed(try SourceTree.text(file))
            for match in call.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
                guard let whole = Range(match.range, in: code),
                      let title = Range(match.range(at: 1), in: code) else { continue }
                let named = code[title].lowercased()
                guard ["key", "token", "secret"].contains(where: named.contains) else { continue }
                if !code[whole].contains("kind: .key") { offenders.append("\(file.lastPathComponent): \(code[title])") }
            }
        }
        #expect(offenders.isEmpty, "key fields typed as passwords: \(offenders)")
    }

    @Test("the page opens on the key when one is stored, on the password otherwise")
    func theFirstChoiceFollowsTheStoredKey() {
        #expect(SubsonicSourceView.initialChoice(storedKey: "") == .password)
        #expect(SubsonicSourceView.initialChoice(storedKey: "schluessel-7") == .key, "a stored key opened on the password")
    }

    @Test("the sentence about the missing fallback stands only under the key with no password typed")
    func theFallbackSentenceShowsOnlyWithoutAPassword() {
        #expect(SubsonicSourceView.fallbackNoteShown(choice: .key, passwordEmpty: true), "no word that the fallback needs the password")
        #expect(!SubsonicSourceView.fallbackNoteShown(choice: .key, passwordEmpty: false))
        #expect(!SubsonicSourceView.fallbackNoteShown(choice: .password, passwordEmpty: true))
    }

    @Test("the sentence about the missing fallback is in the catalog in every language", .needsTheSources)
    func theFallbackSentenceIsInTheCatalog() throws {
        let data = try Data(contentsOf: SourceTree.root.appendingPathComponent("Sources/Localizable.xcstrings"))
        let strings = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["strings"] as? [String: Any]
        let entry = strings?["If the server offers no key, Mär needs the password."] as? [String: Any]
        let languages = Set(((entry?["localizations"] as? [String: Any]) ?? [:]).keys)
        #expect(languages == ["de", "es", "fr", "it"], "the sentence stands in English for: \(languages)")
    }

    @Test("the form shows the choice and one secret field at a time, never both", .needsTheSources)
    func theFormShowsOneSecretField() throws {
        let form = try FetchAnswerTests.squeezedSource("Sources/Views/SubsonicSourceView.swift")
        let branches = "if signInChoice == .password { CredentialField.secret(\"Password\", text: $password, id: \"subsonic-password\") } "
            + "else { CredentialField.secret(\"API key\", text: $apiKey, id: \"subsonic-api-key\", kind: .key) }"
        #expect(form.contains(branches), "the password and the key stand on the page at once, and iOS lays its panel over them")
    }
}
#endif
