// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// One reading of a typed server address for the three forms that store
/// one (Subsonic, Jellyfin, gpodder): without a scheme it is https
/// (`ServerAddressSwitch.address(of:)`), an address with a scheme is read
/// exactly as before, and one without a host gets its own sentence instead
/// of "Enter the server address." while an address stands in the field.
@MainActor
struct SchemelessAddressTests {
    /// Addresses with a scheme the readings must keep as they are: a port,
    /// a path, a trailing slash, http, an umlaut, a space, an escaped space.
    static let withScheme = ["https://h.example:8443/sub/", "http://h.example/sub", "https://müsik.example/sub",
                             "https://h.example/my music", "https://h.example/sub%20x"]

    @Test("an address without a host is named, one without a scheme is readable, an empty one is still missing")
    func anAddressWithoutAHostIsNamed() {
        func missing(_ address: String, user: String = "u") -> SourceReadiness? {
            SourceReadiness.missing(active: true, sourceEnabled: true, servesAnything: true, address: address, username: user)
        }
        #expect(missing("https://") == .unreadableAddress)
        #expect(missing("://x") == .unreadableAddress)
        #expect(missing("https://", user: "") == .unreadableAddress, "the address comes before the account, as on the page")
        #expect(missing("h.example") == nil, "an address without a scheme is read as https")
        #expect(missing("") == .address)
        #expect(missing("   ") == .address)
        #expect(SourceReadiness.unreadableAddress.sentence != SourceReadiness.address.sentence)
        // Anchor: the test button stays pressable, so the press says the sentence.
        #expect(SourceReadiness.fieldsFilled(address: "https://", username: "u"))
        #expect(!SourceReadiness.fieldsFilled(address: "", username: "u"))
    }

    @Test("a Subsonic client takes an address without a scheme as https, and one with a scheme as before")
    func aSubsonicClientReadsAnAddressWithoutAScheme() throws {
        let client = try #require(SubsonicClient(serverURL: "h.example/sub", username: "hoerer", password: "geheim-42"),
                                  "no client for an address without a scheme")
        let request = try #require(client.mediaURL("stream", ["id": "x"]))
        #expect(request.absoluteString.hasPrefix("https://h.example/sub/rest/stream.view"))
        for address in Self.withScheme {
            let before = try #require(URL(string: address))
            let now = try #require(SubsonicClient.address(address), "\(address) is no longer read")
            #expect(now.absoluteString == before.absoluteString, "\(address) reads otherwise: \(now)")
            #expect(SubsonicClient.serverKey(for: now) == SubsonicClient.serverKey(for: before),
                    "the stored key of \(address) moves")
        }
    }

    @Test("a Jellyfin client takes an address without a scheme as https, and one with a scheme as before", .ownStores)
    func aJellyfinClientReadsAnAddressWithoutAScheme() throws {
        func image(_ address: String) -> String? {
            JellyfinClient(serverURL: address, username: "u", password: "p", deviceId: "d",
                           accessToken: "tok", userId: "user").imageURL(itemId: "it", maxWidth: 100)?.absoluteString
        }
        #expect(image("h.example/")?.hasPrefix("https://h.example/Items/it/Images/Primary") == true,
                "an address without a scheme asks no server: \(String(describing: image("h.example/")))")
        #expect(image("https://") == nil, "an address without a host builds a request")
        // A plain public address builds its picture only with the consent.
        let plain = Self.withScheme.filter { $0.hasPrefix("http://") }
        #expect(image(plain[0]) == nil, "a plain public address is asked without the consent")
        for address in plain { CleartextConsent.give(address) }
        for address in Self.withScheme {
            var trimmed = address
            while trimmed.hasSuffix("/") { trimmed.removeLast() }
            let before = try #require(URL(string: trimmed)).appendingPathComponent("Items/it/Images/Primary").absoluteString
            #expect(image(address)?.hasPrefix(before) == true, "\(address) reads otherwise: \(String(describing: image(address)))")
        }
    }

    @Test("the gpodder config takes an address without a scheme as https, and one with a scheme as before")
    func aGPodderConfigReadsAnAddressWithoutAScheme() throws {
        #expect(GPodderSync.baseURL(from: "gpodder.example")?.absoluteString == "https://gpodder.example")
        #expect(GPodderSync.baseURL(from: "https://") == nil)
        for address in Self.withScheme {
            let before = try #require(URL(string: address))
            #expect(GPodderSync.baseURL(from: address)?.absoluteString == before.absoluteString, "\(address) reads otherwise")
        }
    }

    /// Typed forms with and without a server in them. No plain public
    /// address: a picture of it would wait for the consent.
    nonisolated static let typed = ["h.example/sub", " h.example ", "HTTPS://h.example/sub/", "https://h.example:8443/a", "http://127.0.0.1:8096",
                                    "h.example:8096", "", "   ", "https://", "://x", "http://", "/only/a/path"]

    @Test("Subsonic, Jellyfin, gpodder, Pinchflat and the pages read every typed address as the one rule does",
          .ownStores, arguments: Self.typed)
    func theClientsReadByTheOneRule(_ typed: String) {
        let read = ServerAddressSwitch.address(of: typed)
        #expect(SubsonicClient.address(typed) == read, "Subsonic")
        #expect(GPodderSync.baseURL(from: typed) == read, "gpodder")
        #expect(PinchflatClient.normalizedServerURL(from: typed) == read, "Pinchflat")
        let picture = JellyfinClient(serverURL: typed, username: "u", password: "p", deviceId: "d",
                                     accessToken: "tok", userId: "user").imageURL(itemId: "it", maxWidth: 100)
        #expect(picture?.host == read?.host && picture?.port == read?.port && picture?.scheme?.lowercased() == read?.scheme?.lowercased(),
                "Jellyfin asks \(picture?.host ?? "no server")")
        let missing = SourceReadiness.missing(active: true, sourceEnabled: true, servesAnything: true, address: typed, username: "u")
        let isEmpty = typed.trimmingCharacters(in: .whitespaces).isEmpty
        #expect(missing == (isEmpty ? .address : read == nil ? .unreadableAddress : nil), "the pages")
    }

    @Test("gpodder names an unreadable address with the sentence of SourceReadiness, an empty one as before")
    func gpodderNamesAnUnreadableAddress() {
        let unreadable = SourceReadiness.unreadableAddress.sentence
        #expect(GPodderSync.notReadySentence(address: "https://", username: "u") == unreadable)
        #expect(GPodderSync.notReadySentence(address: "://x", username: "u") == unreadable)
        let before = String(localized: "Please fill in server, username and password.")
        #expect(GPodderSync.notReadySentence(address: "", username: "u") == before)
        #expect(GPodderSync.notReadySentence(address: "  ", username: "u") == before)
        #expect(GPodderSync.notReadySentence(address: "gpodder.example", username: "") == before,
                "a readable address without a config is the old case")
    }

    @Test("the test, the resolution of a conflict and continuing name an unreadable address, and missing fields as before", .ownStores,
          arguments: ["https://", ""])
    func gpodderAsksTheRuleEverywhere(_ address: String) async {
        AppStorageKeys.gpodderServerURLValue = address
        AppStorageKeys.gpodderUsernameValue = "u"
        let sentence = address.isEmpty ? String(localized: "Please fill in server, username and password.")
            : SourceReadiness.unreadableAddress.sentence
        let gpodder = GPodderSync.shared
        #expect(await gpodder.testConnection() == sentence, "the test")
        #expect(await gpodder.continueWithThisAccount() == sentence, "continuing")
        let snapshot = GPodderSync.ConflictSnapshot(localNorms: [], serverNorms: [], localRaw: [:], serverRaw: [:])
        #expect(await gpodder.applyConflictResolution(GPodderConflictResolution.Actions(), snapshot: snapshot) == sentence, "the resolution")
    }

    @Test("Pinchflat reads an address as the one rule does, an empty scheme too")
    func pinchflatReadsByTheOneRule() {
        for typed in ["tube.x.y", "  tube.x.y/a ", "http://h:8945", "https://h/", "h:8945", "https://", "   ", "://x"] {
            #expect(PinchflatClient.normalizedServerURL(from: typed) == ServerAddressSwitch.address(of: typed), "\(typed) reads otherwise")
        }
        #expect(PinchflatClient.normalizedServerURL(from: "://x") == nil, "an empty scheme names no server")
    }

    @Test("the place of an address keeps umlaut, space and escaped space as before")
    func thePlaceKeepsItsReading() {
        #expect(ServerAddressSwitch.serverKey(of: "https://müsik.example/sub") == "müsik.example/sub")
        #expect(ServerAddressSwitch.serverKey(of: "müsik.example/sub") == "müsik.example/sub")
        #expect(ServerAddressSwitch.serverKey(of: "https://h.example/my music") == "h.example/my music")
        #expect(ServerAddressSwitch.serverKey(of: "https://h.example/sub%20x") == "h.example/sub x")
        #expect(ServerAddressSwitch.serverKey(of: "https://h.example:8443/Sub/") == "h.example:8443/sub")
        #expect(!ServerAddressSwitch.isSwitch(from: "https://müsik.example/sub", to: "https://xn--msik-0ra.example/sub"),
                "the same host in two spellings is another server")
    }
}
#endif
