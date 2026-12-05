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

    @Test("a Jellyfin client takes an address without a scheme as https, and one with a scheme as before")
    func aJellyfinClientReadsAnAddressWithoutAScheme() throws {
        func image(_ address: String) -> String? {
            JellyfinClient(serverURL: address, username: "u", password: "p", deviceId: "d",
                           accessToken: "tok", userId: "user").imageURL(itemId: "it", maxWidth: 100)?.absoluteString
        }
        #expect(image("h.example/")?.hasPrefix("https://h.example/Items/it/Images/Primary") == true,
                "an address without a scheme asks no server: \(String(describing: image("h.example/")))")
        #expect(image("https://") == nil, "an address without a host builds a request")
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

    @Test("the three clients read by the one rule", .needsTheSources)
    func theClientsReadByTheOneRule() throws {
        let subsonic = try FetchAnswerTests.squeezedSource("Sources/Networking/SubsonicClient.swift")
        #expect(subsonic.contains("nonisolated static func address(_ setting: String) -> URL? { ServerAddressSwitch.address(of: setting) }"))
        let jellyfin = try FetchAnswerTests.squeezedSource("Sources/Networking/JellyfinClient.swift")
        #expect(jellyfin.contains("guard let url = ServerAddressSwitch.address(of: raw) else { throw JellyfinError.badURL }"))
        let gpodder = try FetchAnswerTests.squeezedSource("Sources/Networking/GPodderSync.swift")
        #expect(gpodder.contains("nonisolated static func baseURL(from stored: String) -> URL? { ServerAddressSwitch.address(of: stored) }"))
        #expect(gpodder.contains("let url = Self.baseURL(from: AppStorageKeys.gpodderServerURLValue)"),
                "the config reads the address on its own")
        let readiness = try FetchAnswerTests.squeezedSource("Sources/Models/SourceReadiness.swift")
        #expect(readiness.contains("if ServerAddressSwitch.address(of: address) == nil { return .unreadableAddress }"))
    }

    @Test("the sentence of an unreadable address stands in all five languages")
    func theSentenceStandsInEveryLanguage() throws {
        let data = try Data(contentsOf: SourceTree.root.appendingPathComponent("Sources/Localizable.xcstrings"))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let strings = try #require(json?["strings"] as? [String: Any], "the catalog was not read")
        let key = "This address cannot be read. Enter it like https://music.example.org."
        let entry = strings[key] as? [String: Any]
        #expect(entry != nil, "the key is not in the catalog")
        let localizations = entry?["localizations"] as? [String: Any] ?? [:]
        func value(_ language: String) -> String? {
            ((localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
        }
        #expect(value("de") == "Diese Adresse lässt sich nicht lesen. Gib sie so ein: https://music.example.org.")
        for language in ["es", "fr", "it"] {
            #expect(value(language)?.contains("https://music.example.org") == true, "\(language) has no sentence")
        }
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
