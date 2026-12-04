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

    @Test("over http the switch stays away and the sentence about https stands")
    func overHttpTheSwitchStaysAway() {
        let host = Self.fresh()
        defer { Self.forget(host) }
        Self.storeChoice(host)
        #expect(!SubsonicSourceView.keySwitchShown(address: "http://\(host)/sub"), "kein Schalter ueber http")
        #expect(SubsonicSourceView.keyNeedsEncryptionShown(address: "http://\(host)/sub"), "der https-Satz steht")
    }

    @Test("over https the switch stands, and on")
    func overHttpsTheSwitchStays() {
        let host = Self.fresh()
        defer { Self.forget(host) }
        Self.storeChoice(host)
        #expect(SubsonicSourceView.keySwitchShown(address: "https://\(host)/sub"))
        #expect(SubsonicSourceView.keySignInChosen(address: "https://\(host)/sub"))
        #expect(!SubsonicSourceView.keyNeedsEncryptionShown(address: "https://\(host)/sub"))
        #expect(!SubsonicSourceView.keyNeedsEncryptionShown(address: "http://\(Self.fresh())/sub"),
                "ohne Angebot und Wahl kein Satz")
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

    @Test("where the switch stands on, the request carries the key; nowhere a switch the wire does not follow")
    func theFormAndTheWireAgree() {
        let host = Self.fresh()
        defer { Self.forget(host) }
        Self.storeChoice(host)
        for address in ["https://\(host)/sub", "http://\(host)/sub"] {
            let shownOn = SubsonicSourceView.keySwitchShown(address: address)
                && SubsonicSourceView.keySignInChosen(address: address)
            #expect(shownOn == (Self.firstName(address) == "apiKey"), "\(address): Schalter \(shownOn)")
        }
    }

    @Test("the switch asks the transport, and the form forgets the choice before it writes the address", .needsTheSources)
    func theFormAsksTheTransport() throws {
        let form = try FetchAnswerTests.squeezedSource("Sources/Views/SubsonicSourceView.swift")
        #expect(form.contains("guard let server = signInServer(address), keyMayTravel(address) else { return false }"),
                "der Schalter fragt den Transport")
        #expect(form.contains("} else if Self.keyNeedsEncryptionShown(address: serverURL) {"),
                "an seiner Stelle der https-Satz")
        let drop = try #require(form.range(of: "SubsonicProvider.forgetKeyChoiceOnDrop(to: address)"), "das Formular vergisst die Wahl nicht")
        let write = try #require(form.range(of: "AppStorageKeys.subsonicServerURLValue = trimmedURL"))
        #expect(drop.lowerBound < write.lowerBound, "die Wahl geht vor dem Schreiben der Adresse")
    }
}
#endif
