// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The key sign-in of a Subsonic server over an address that is not
/// encrypted: the form shows no switch the wire does not follow, and the
/// same server saved over http forgets the key chosen and offered under
/// https. Synchronous on the main actor, so no other case runs between the
/// steps of one that writes the stored address.
@MainActor
@Suite(.serialized)
struct SubsonicKeyDropTests {
    static func fresh() -> String { "keydrop-\(UUID().uuidString.lowercased()).test" }

    /// The stored key choice of `host/sub`: offered and chosen.
    static func storeChoice(_ host: String) {
        SubsonicClient.noteKeyOffered(server: "\(host)/sub")
        SubsonicClient.persistSignIn(.apiKey, server: "\(host)/sub")
    }

    static func forget(_ host: String) {
        AppStorageKeys.set(nil, for: "subsonicSignIn.\(host)/sub")
        AppStorageKeys.set(nil, for: "subsonicKeyOffered.\(host)/sub")
    }

    static func firstName(_ address: String) -> String? {
        let client = SubsonicClient(serverURL: address, username: "hoerer", password: "geheim-42")
        return SubsonicSignInTests.names(client?.mediaURL("stream", ["id": "x"])).first
    }

    @Test("over http the offer is not said and the sentence about https stands, also for a filled field")
    func overHttpTheSwitchStaysAway() {
        let host = Self.fresh()
        defer { Self.forget(host) }
        Self.storeChoice(host)
        #expect(!SubsonicSourceView.keyOfferShown(address: "http://\(host)/sub", keyFilled: false), "kein Angebot ueber http")
        #expect(SubsonicSourceView.keyNeedsEncryptionShown(address: "http://\(host)/sub"), "der https-Satz steht")
        #expect(SubsonicSourceView.keyNeedsEncryptionShown(address: "http://\(Self.fresh())/sub", keyFilled: true),
                "ein gefuelltes Feld ueber http sagt den https-Satz")
    }

    @Test("over https an old choice stands and signs in with the key, without the https sentence")
    func overHttpsTheSwitchStays() {
        let host = Self.fresh()
        defer { Self.forget(host) }
        Self.storeChoice(host)
        #expect(SubsonicSourceView.keySignInChosen(address: "https://\(host)/sub"))
        #expect(Self.firstName("https://\(host)/sub") == "apiKey")
        #expect(!SubsonicSourceView.keyNeedsEncryptionShown(address: "https://\(host)/sub"))
        #expect(!SubsonicSourceView.keyNeedsEncryptionShown(address: "http://\(Self.fresh())/sub"),
                "ohne Angebot, Wahl und Feld kein Satz")
    }

    @Test("the same server saved over http forgets the key chosen and offered; the way up keeps them")
    func droppingEncryptionForgetsTheChoice() {
        let stored = AppStorageKeys.subsonicServerURLValue
        defer { AppStorageKeys.subsonicServerURLValue = stored }
        let host = Self.fresh()
        defer { Self.forget(host) }
        Self.storeChoice(host)
        AppStorageKeys.subsonicServerURLValue = "https://\(host)/sub"
        #expect(SubsonicProvider.forgetKeyChoiceOnDrop(to: "http://\(host)/sub"))
        #expect(SubsonicClient.negotiatedSignIn(server: "\(host)/sub") == nil, "die Wahl ist vergessen")
        #expect(!SubsonicClient.keyOffered(server: "\(host)/sub"), "das Angebot ist vergessen")
        #expect(Self.firstName("https://\(host)/sub") == "u", "zurueck auf https fragt der Server neu")

        let up = Self.fresh()
        defer { Self.forget(up) }
        Self.storeChoice(up)
        AppStorageKeys.subsonicServerURLValue = "http://\(up)/sub"
        #expect(!SubsonicProvider.forgetKeyChoiceOnDrop(to: "https://\(up)/sub"))
        #expect(SubsonicClient.negotiatedSignIn(server: "\(up)/sub") == .apiKey, "der Weg hinauf behaelt die Wahl")
        #expect(SubsonicClient.keyOffered(server: "\(up)/sub"))
    }

    @Test("where the https sentence stands, the request carries no key; nowhere a sentence the wire does not follow")
    func theFormAndTheWireAgree() {
        let host = Self.fresh()
        defer { Self.forget(host) }
        Self.storeChoice(host)
        for address in ["https://\(host)/sub", "http://\(host)/sub"] {
            let needsHttps = SubsonicSourceView.keyNeedsEncryptionShown(address: address)
            #expect(needsHttps == (Self.firstName(address) != "apiKey"), "\(address): https-Satz \(needsHttps)")
        }
    }

    @Test("the offer asks the transport, and the form forgets the choice before it writes the address", .needsTheSources)
    func theFormAsksTheTransport() throws {
        let form = try FetchAnswerTests.squeezedSource("Sources/Views/SubsonicSourceView.swift")
        #expect(form.contains("SubsonicKeyNote.below(keyFilled: keyFilled, keyMayTravel: keyMayTravel(address),"),
                "the line does not ask the transport")
        #expect(form.contains("case .needsEncryption: SubsonicClient.SubsonicError.keySignInNeedsEncryption.errorDescription"),
                "over http the https sentence does not stand")
        let drop = try #require(form.range(of: "SubsonicProvider.forgetKeyChoiceOnDrop(to: address)"), "das Formular vergisst die Wahl nicht")
        let write = try #require(form.range(of: "AppStorageKeys.subsonicServerURLValue = trimmedURL"))
        #expect(drop.lowerBound < write.lowerBound, "die Wahl geht vor dem Schreiben der Adresse")
    }

    /// The stored address and password before a case that walks the form's
    /// way, back after it.
    static func keepingTheStoredAccount(_ body: () -> Void) {
        let address = AppStorageKeys.subsonicServerURLValue
        let password = AppStorageKeys.subsonicStoredPassword?.reveal()
        let key = AppStorageKeys.subsonicStoredApiKey?.reveal()
        defer {
            AppStorageKeys.subsonicServerURLValue = address
            if let password { _ = AppStorageKeys.setSubsonicPassword(password) }
            if let key { _ = AppStorageKeys.setSubsonicApiKey(key) }
        }
        body()
    }

    @Test("a stored address without a scheme, then the same server over http: the key chosen and offered under https go")
    func aStoredAddressWithoutSchemeForgetsToo() {
        Self.keepingTheStoredAccount {
            let host = Self.fresh()
            defer { Self.forget(host) }
            // The values stand only from the time with https: the sign-in
            // writes nothing for an address without a scheme.
            AppStorageKeys.subsonicServerURLValue = "https://\(host)/sub"
            SubsonicClient.persistSignIn(.apiKey, server: "\(host)/sub")
            SubsonicClient.noteKeyOffered(server: "\(host)/sub")
            #expect(SubsonicClient.negotiatedSignIn(server: "\(host)/sub") == .apiKey, "the precondition: the key was chosen")
            // The person types the same server without a scheme: no drop.
            let plain = SubsonicSourceView.storeAddress(serverURL: "\(host)/sub", username: "", password: "")
            #expect(!plain.dropped)
            #expect(AppStorageKeys.subsonicServerURLValue == "\(host)/sub")
            #expect(SubsonicClient.negotiatedSignIn(server: "\(host)/sub") == .apiKey, "the same server without a scheme forgot the choice")
            // Then over http: the drop is told, and the key goes with it.
            let http = SubsonicSourceView.storeAddress(serverURL: "http://\(host)/sub", username: "", password: "")
            #expect(http.dropped)
            #expect(SubsonicClient.negotiatedSignIn(server: "\(host)/sub") == nil, "the choice stays behind an address without a scheme")
            #expect(!SubsonicClient.keyOffered(server: "\(host)/sub"), "the offer stays behind an address without a scheme")
        }
    }

    @Test("one reading of an address: without a scheme it is https, and its server key is the one of https")
    func oneReadingOfAnAddress() throws {
        #expect(ServerAddressSwitch.address(of: "h.example/sub")?.absoluteString == "https://h.example/sub")
        #expect(ServerAddressSwitch.address(of: " h.example:8080/sub ")?.absoluteString == "https://h.example:8080/sub")
        #expect(ServerAddressSwitch.address(of: "http://h.example/sub")?.absoluteString == "http://h.example/sub")
        #expect(ServerAddressSwitch.address(of: "") == nil)
        #expect(ServerAddressSwitch.address(of: "https://") == nil)
        let https = try #require(URL(string: "https://h.example/sub"))
        let read = try #require(ServerAddressSwitch.address(of: "h.example/sub"))
        #expect(SubsonicClient.serverKey(for: read) == SubsonicClient.serverKey(for: https))
    }

    @Test("both sides of a drop read the address by the one rule, and the form writes it in one place", .needsTheSources)
    func bothSidesReadTheSameAddress() throws {
        let provider = try FetchAnswerTests.squeezedSource("Sources/Providers/SubsonicProvider.swift")
        #expect(provider.contains("let server = ServerAddressSwitch.address(of: stored).map(SubsonicClient.serverKey(for:))"),
                "the key of the stored server is read by the client, which takes no address without a scheme")
        #expect(!provider.contains("let server = serverAddress(stored).map(SubsonicClient.serverKey(for:))"))
        let rule = try FetchAnswerTests.squeezedSource("Sources/Models/ServerAddressSwitch.swift")
        #expect(rule.contains("private static func scheme(of address: String) -> String { Self.address(of: address)?.scheme?.lowercased() ?? \"https\" }"))
        #expect(rule.contains("private static func place(of address: String) -> Place? { guard let url = Self.address(of: address)"))
        let form = try FetchAnswerTests.squeezedSource("Sources/Views/SubsonicSourceView.swift")
        // A committed save walks the address part; a switch moved while the
        // field is half typed does not.
        #expect(form.contains("private func save(committed: Bool) {"), "save is gone")
        #expect(form.contains("let stored = Self.storeAddress(serverURL: field, username: username, password: password, apiKey: apiKey)"),
                "save does not walk the address part")
        #expect(form.ranges(of: "AppStorageKeys.subsonicServerURLValue =").count == 1, "the form writes the address in another place")
    }

    @Test("the way up and the same address without a scheme keep the choice")
    func theWayUpKeepsTheChoice() {
        Self.keepingTheStoredAccount {
            let host = Self.fresh()
            defer { Self.forget(host) }
            AppStorageKeys.subsonicServerURLValue = "https://\(host)/sub"
            SubsonicClient.persistSignIn(.apiKey, server: "\(host)/sub")
            AppStorageKeys.subsonicServerURLValue = "\(host)/sub"
            #expect(!SubsonicProvider.forgetKeyChoiceOnDrop(to: "https://\(host)/sub"))
            #expect(!SubsonicProvider.forgetKeyChoiceOnDrop(to: "\(host)/sub"))
            #expect(SubsonicClient.negotiatedSignIn(server: "\(host)/sub") == .apiKey)
        }
    }

    @Test("a typed address is stored as the draft rule reads it, without a line break")
    func storeAddressTakesTheTypedAddress() {
        Self.keepingTheStoredAccount {
            let host = Self.fresh()
            defer { Self.forget(host) }
            _ = SubsonicSourceView.storeAddress(serverURL: " https://\(host)/sub\n", username: "", password: "")
            #expect(AppStorageKeys.subsonicServerURLValue == "https://\(host)/sub", "the address kept its line break")
        }
    }
}
#endif
