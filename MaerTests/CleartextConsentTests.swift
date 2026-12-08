// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Nothing goes to a public http address without the person's consent: no
/// sign-in, no request in the background. The consent is kept per exact
/// address, a changed address asks anew, signing out forgets it, and a source
/// that was signed in over public http before has the consent.
struct CleartextConsentTests {
    private func defaults() -> UserDefaults {
        let suite = "cleartext-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suite)!
        store.removePersistentDomain(forName: suite)
        return store
    }

    @Test("the consent is kept per exact address: case of the host and a trailing slash are the same address, another port, path or host is not")
    func perExactAddress() {
        let store = defaults()
        let address = "http://music.example.com:4533/sub"
        #expect(!CleartextConsent.isGiven(address, defaults: store))
        CleartextConsent.give(address, defaults: store)
        #expect(CleartextConsent.isGiven(address, defaults: store))
        #expect(CleartextConsent.isGiven("http://Music.Example.com:4533/sub/", defaults: store))
        for other in ["http://music.example.com:4534/sub", "http://music.example.com:4533/other",
                      "http://music.example.org:4533/sub", "http://music.example.com/sub"] {
            #expect(!CleartextConsent.isGiven(other, defaults: store), "\(other) has the consent")
        }
        CleartextConsent.forget(address, defaults: store)
        #expect(!CleartextConsent.isGiven(address, defaults: store), "signing out did not forget")
    }

    @Test("a request may go: encrypted and at home always, public http only with the consent")
    func mayReach() {
        let store = defaults()
        #expect(CleartextConsent.mayReach("https://music.example.com", defaults: store))
        #expect(CleartextConsent.mayReach("http://192.168.1.20:4533", defaults: store))
        #expect(CleartextConsent.mayReach("http://box.tail1234.ts.net", defaults: store))
        #expect(!CleartextConsent.mayReach("http://music.example.com", defaults: store), "a public http address went out without consent")
        CleartextConsent.give("http://music.example.com", defaults: store)
        #expect(CleartextConsent.mayReach("http://music.example.com", defaults: store))
    }

    @Test("the question comes only where the consent is missing, and asks anew for a changed address")
    func theQuestionFollowsTheConsent() {
        let address = "http://consent-\(UUID().uuidString.prefix(8).lowercased()).example.com"
        defer { CleartextConsent.forget(address) }
        #expect(CleartextAddress.asksBeforeSignIn(address))
        CleartextConsent.give(address)
        #expect(!CleartextAddress.asksBeforeSignIn(address), "asked again after the consent")
        #expect(CleartextAddress.asksBeforeSignIn(address + ":8080"), "a changed address did not ask")
    }

    @Test("the step of the update: a source set up over public http before has the consent, once")
    func theUpdateCountsAsAgreed() {
        let store = defaults()
        CleartextConsent.seedFromConfigured(["http://old.example.com", "https://safe.example.com", "http://10.0.0.5"],
                                            defaults: store)
        #expect(CleartextConsent.isGiven("http://old.example.com", defaults: store), "a source set up before broke off")
        #expect(!CleartextConsent.isGiven("http://10.0.0.5", defaults: store), "a home address needs no consent and gets none")
        CleartextConsent.seedFromConfigured(["http://later.example.com"], defaults: store)
        #expect(!CleartextConsent.isGiven("http://later.example.com", defaults: store),
                "a source set up after the update got the consent without the question")
    }

    @Test("without consent the Pinchflat door sends nothing and says why")
    func aDoorRefusesWithoutConsent() async throws {
        let base = try #require(URL(string: "http://pinchflat-\(UUID().uuidString.prefix(8).lowercased()).example.com"))
        await #expect(throws: CleartextRefusal.self) {
            _ = try await PinchflatClient.fetchFeedURLs(base: base, token: "t", login: (user: "u", password: "p"))
        }
    }

    /// The one door of each source, and the call that sends.
    static let doors: [(file: String, sends: String)] = [
        ("Sources/Networking/APIClient.swift", "let (data, http) = try await HTTP.data(for: request, lane: .api, repeatable: repeatable)"),
        ("Sources/Networking/APIClient.swift", "guard let (_, http) = try? await HTTP.data(for: request, lane: .stream)"),
        ("Sources/Networking/SubsonicClient.swift", "(data, http) = try await RequestRetryPolicy.fetch( URLRequest(url: url), redirects: redirects,"),
        ("Sources/Networking/SubsonicClient.swift", "let (data, _) = try await RequestRetryPolicy.fetch(URLRequest(url: url))"),
        ("Sources/Networking/JellyfinClient.swift", "return try await RequestRetryPolicy.fetch(request, repeatable: repeatable)"),
        ("Sources/Networking/GPodderClient.swift", "do { (data, resp) = try await HTTP.data(for: req, lane: .cookies, retry: false) }"),
        ("Sources/Networking/PinchflatClient.swift", "(data, response) = try await HTTP.data(for: request, lane: .api)"),
    ]

    @Test("every source's door asks for the consent before it sends", .needsTheSources)
    func everyDoorAsks() throws {
        for door in Self.doors {
            let text = try FetchAnswerTests.squeezedSource(door.file)
            let sends = try #require(text.range(of: door.sends), "the precondition: \(door.file) sends as read")
            let before = text[..<sends.lowerBound]
            let asked = before.range(of: "CleartextConsent.mayReach(", options: .backwards)
            #expect(asked != nil, "\(door.file) sends without asking for the consent")
        }
    }

    @Test("signing out forgets the consent, and only the question gives it", .needsTheSources)
    func signingOutForgets() throws {
        for file in ["Sources/ViewModels/AuthViewModel.swift", "Sources/Networking/GPodderSync.swift",
                     "Sources/Networking/PinchflatClient.swift"] {
            #expect(try FetchAnswerTests.squeezedSource(file).contains("CleartextConsent.forget("), "\(file) forgets nothing")
        }
        let texts = ProjectFileIntegrityTests.sourceTexts(in: ["Sources"])
        let giving = texts.filter { SyncContractFenceTests.stripped($0.text).contains("CleartextConsent.give(") }.map(\.name)
        #expect(giving == ["CleartextHint.swift"], "the consent is given elsewhere: \(giving)")
        let seeding = texts.filter { SyncContractFenceTests.stripped($0.text).contains("CleartextConsent.seedFromConfigured(") }.map(\.name)
        #expect(seeding.count == 1, "the step of the update runs in \(seeding.count) places")
    }
}
#endif
