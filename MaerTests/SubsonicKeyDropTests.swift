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
/// https.
@MainActor
@Suite(.ownStores)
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
        #expect(SubsonicSourceView.keyNote(address: "http://\(host)/sub", keyFilled: false) == .needsEncryption,
                "over http the form offers the key or says nothing about https")
        #expect(SubsonicSourceView.keyNote(address: "http://\(Self.fresh())/sub", keyFilled: true) == .needsEncryption,
                "a filled field over http does not say the sentence about https")
    }

    @Test("over https an old choice stands and signs in with the key, without the https sentence")
    func overHttpsTheSwitchStays() {
        let host = Self.fresh()
        defer { Self.forget(host) }
        Self.storeChoice(host)
        #expect(SubsonicClient.negotiatedSignIn(server: "\(host)/sub") == .apiKey)
        #expect(Self.firstName("https://\(host)/sub") == "apiKey")
        #expect(SubsonicSourceView.keyNote(address: "https://\(host)/sub", keyFilled: false) == .offered)
        #expect(SubsonicSourceView.keyNote(address: "http://\(Self.fresh())/sub", keyFilled: false) == nil,
                "a sentence without an offer, a choice or a filled field")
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
            let needsHttps = SubsonicSourceView.keyNote(address: address, keyFilled: false) == .needsEncryption
            #expect(needsHttps == (Self.firstName(address) != "apiKey"), "\(address): https-Satz \(needsHttps)")
        }
    }

    @Test("a stored address without a scheme, then the same server over http: the key chosen and offered under https go")
    func aStoredAddressWithoutSchemeForgetsToo() {
        let host = Self.fresh()
        // The values stand only from the time with https: the sign-in
        // writes nothing for an address without a scheme.
        AppStorageKeys.subsonicServerURLValue = "https://\(host)/sub"
        Self.storeChoice(host)
        #expect(SubsonicClient.negotiatedSignIn(server: "\(host)/sub") == .apiKey, "the precondition: the key was chosen")
        // The person types the same server without a scheme: no drop.
        let plain = SubsonicSourceView.storeAddress(serverURL: "\(host)/sub", username: "", password: "")
        #expect(!plain.dropped)
        #expect(AppStorageKeys.subsonicServerURLValue == "\(host)/sub")
        #expect(SubsonicClient.negotiatedSignIn(server: "\(host)/sub") == .apiKey, "the same server without a scheme forgot the choice")
        // Then over http: the drop is told, and the key goes with it.
        let http = SubsonicSourceView.storeAddress(serverURL: "http://\(host)/sub", username: "", password: "")
        #expect(http.dropped)
        #expect(AppStorageKeys.subsonicServerURLValue == "http://\(host)/sub")
        #expect(SubsonicClient.negotiatedSignIn(server: "\(host)/sub") == nil, "the choice stays behind an address without a scheme")
        #expect(!SubsonicClient.keyOffered(server: "\(host)/sub"), "the offer stays behind an address without a scheme")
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

    @Test("both sides of a drop read an address by the one rule: with and without a scheme it is one server")
    func bothSidesReadTheSameAddress() {
        for stored in ["h.example/sub", " h.example/sub ", "https://h.example/sub"] {
            #expect(!ServerAddressSwitch.isSwitch(from: stored, to: "https://h.example/sub"), "\(stored) reads as another server")
            #expect(!ServerAddressSwitch.dropsEncryption(from: stored, to: "h.example/sub"), "\(stored) loses its encryption")
            #expect(ServerAddressSwitch.dropsEncryption(from: stored, to: "http://h.example/sub"), "\(stored) is not read as https")
            #expect(!ServerAddressSwitch.dropsEncryption(from: "http://h.example/sub", to: stored), "the way up reads as a drop")
        }
        #expect(ServerAddressSwitch.isSwitch(from: "h.example/sub", to: "other.example/sub"))
    }

    @Test("the way up and the same address without a scheme keep the choice")
    func theWayUpKeepsTheChoice() {
        let host = Self.fresh()
        SubsonicClient.persistSignIn(.apiKey, server: "\(host)/sub")
        AppStorageKeys.subsonicServerURLValue = "\(host)/sub"
        #expect(!SubsonicProvider.forgetKeyChoiceOnDrop(to: "https://\(host)/sub"))
        #expect(!SubsonicProvider.forgetKeyChoiceOnDrop(to: "\(host)/sub"))
        #expect(SubsonicClient.negotiatedSignIn(server: "\(host)/sub") == .apiKey)
    }
}
#endif
