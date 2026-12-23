// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Security
@testable import Maer

/// A service's key the keychain did not take. Nothing held means nothing
/// held: the hold says so, a sign-in stops before its password, a
/// handshake does not open, the acceptance of a new key does not carry the
/// account over, and the status line of the sync says the sentence until a
/// way goes through.
@MainActor
@Suite(.ownStores)
struct ServiceKeyPinHoldTests {
    /// The keychain refuses the add, as a locked device does.
    nonisolated private static let refuse: @Sendable (CFDictionary) -> OSStatus = { _ in errSecInteractionNotAllowed }
    private static let refused = Int(errSecInteractionNotAllowed)

    private func freshHost() -> URL {
        URL(string: "https://\(UUID().uuidString.lowercased()).test")!
    }

    // MARK: - The hold

    @Test("a hold the keychain refuses says false, and no key is held; so does an empty one and one without an account")
    func aRefusedHoldSaysSo() throws {
        let host = freshHost()
        #expect(!ServiceKeyPin.hold("AAAA-BBBB", for: host, adding: Self.refuse))
        #expect(ServiceKeyPin.read(for: host) == .none, "nothing was held")
        #expect(ServiceKeyPin.failedStatus(for: host) == errSecInteractionNotAllowed, "the status is kept for the sentence")
        #expect(!ServiceKeyPin.hold("", for: host), "an empty fingerprint holds nothing")
        #expect(!ServiceKeyPin.hold("AAAA-BBBB", for: URL(fileURLWithPath: "/tmp/nothing")), "no host, no account, nothing held")
        #expect(ServiceKeyPin.hold("AAAA-BBBB", for: host), "the same hold the keychain takes says so")
        #expect(ServiceKeyPin.failedStatus(for: host) == nil)
    }

    // MARK: - The sign-in

    @Test("a sign-in whose key the keychain refuses stops at the meeting: no salt, no token, the status in its result")
    func theSignInStopsBeforeThePassword() async throws {
        let host = freshHost()
        let transport = MaerSyncCarrierTests.FakeTransport()
        let outcome = await MaerSyncSignIn.perform(address: host.absoluteString, owner: "owner-a", password: "s",
                                                   device: "dev-a", transport: transport, pinAdding: Self.refuse)
        #expect(outcome == .keyPinNotStored(status: errSecInteractionNotAllowed))
        #expect(transport.keyRequests == 1, "the key was met")
        #expect(transport.saltRequests == 0, "nothing of the password was asked for")
        #expect(transport.tokenRequests == 0, "no token was asked for")
        #expect(ServiceKeyPin.read(for: host) == .none)
    }

    @Test("a change of password stops at the same meeting")
    func theChangeStopsToo() async throws {
        let host = freshHost()
        let transport = MaerSyncCarrierTests.FakeTransport()
        let outcome = await MaerSyncSignIn.changePassword(address: host.absoluteString, owner: "owner-a",
                                                          current: "old-password-1", new: "new-password-22",
                                                          repeated: "new-password-22", device: "dev-a",
                                                          transport: transport, pinAdding: Self.refuse)
        #expect(outcome == .keyPinNotStored(status: errSecInteractionNotAllowed))
        #expect(transport.saltRequests == 0)
        #expect(transport.tokenRequests == 0)
    }

    // MARK: - The acceptance

    @Test("accepting a new key the keychain refuses says false and leaves the held key")
    func theAcceptanceSaysSo() throws {
        let host = freshHost()
        #expect(ServiceKeyPin.hold("AAAA-BBBB", for: host))
        #expect(!MaerSyncSignIn.acceptKey("CCCC-DDDD", forAddress: host.absoluteString, pinAdding: Self.refuse))
        #expect(ServiceKeyPin.read(for: host).held == "AAAA-BBBB", "the held key stays")
        #expect(!MaerSyncSignIn.acceptKey("CCCC-DDDD", forAddress: ""), "an acceptance without an address says it is held")
    }

    /// The app's session reads this case's access; before the case ends it
    /// reads again without one.
    @Test("an acceptance the keychain refuses leaves the session as it is and has a status for the page's sentence")
    func theAcceptanceCarriesOnlyAfterAHold() throws {
        let session = MaerSyncCarriers.session
        defer {
            KeychainStore.delete(forKey: KeychainKey.maerSyncToken)
            session.reloadAccess()
        }
        let base = try #require(URL(string: "https://sync.example.test"))
        #expect(ServiceKeyPin.hold("AAAA-BBBB", for: base))
        AppStorageKeys.maerSyncURLValue = base.absoluteString
        AppStorageKeys.maerSyncOwnerValue = "probe"
        AppStorageKeys.setMaerSyncToken("token-one")
        session.reloadAccess()
        try #require(session.access == MaerSyncAccess(baseURL: base, token: "token-one"), "the precondition: the session is signed in")

        // A session that read its access again would now hold the second one.
        AppStorageKeys.setMaerSyncToken("token-two")
        #expect(!MaerSyncSignIn.acceptKey("CCCC-DDDD", forAddress: base.absoluteString, pinAdding: Self.refuse))
        #expect(session.access == MaerSyncAccess(baseURL: base, token: "token-one"), "a key nobody holds let the session go on")
        #expect(MaerSyncSignIn.keyNotStoredStatus(forAddress: base.absoluteString) == errSecInteractionNotAllowed)
    }

    // MARK: - The tunnel

    @Test("a handshake whose first key the keychain refuses throws with the status and opens nothing")
    func theHandshakeDoesNotOpen() async throws {
        let base = freshHost()
        let service = MaerSyncTunnelTests.FakeService()
        let tunnel = MaerSyncTunnel(base: base, wire: { request in try await service.answer(request) },
                                    pinAdding: Self.refuse)
        await #expect(throws: MaerSyncFailure.keyPinNotStored(status: errSecInteractionNotAllowed)) {
            try await tunnel.exchange(method: "GET", target: "/v1/doc/stands", headers: [:], body: Data())
        }
        #expect(await service.handshakes == 0, "no handshake went out against a key never held")
        #expect(ServiceKeyPin.read(for: base) == .none)
    }

    @Test("guard: a first key the keychain takes opens as before, and a held key goes on without a hold")
    func aHeldKeyOpens() async throws {
        let base = freshHost()
        let service = MaerSyncTunnelTests.FakeService()
        await service.set { _, _, _ in (200, ["ETag": "1"], Data()) }
        let adds = Counter()
        let counting: @Sendable (CFDictionary) -> OSStatus = { item in adds.bump(); return KeychainCalls.current.add(item) }
        let first = MaerSyncTunnel(base: base, wire: { request in try await service.answer(request) }, pinAdding: counting)
        _ = try await first.exchange(method: "GET", target: "/v1/doc/stands", headers: [:], body: Data())
        #expect(ServiceKeyPin.read(for: base).held == (await service.fingerprint), "the first meeting held the key")
        #expect(adds.value == 1)
        let again = MaerSyncTunnel(base: base, wire: { request in try await service.answer(request) }, pinAdding: counting)
        _ = try await again.exchange(method: "GET", target: "/v1/doc/stands", headers: [:], body: Data())
        #expect(adds.value == 1, "the same key went on without a hold")
        #expect(await service.handshakes == 2)
    }

    /// Unchecked because the count is written and read under its own lock.
    nonisolated final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func bump() { lock.withLock { count += 1 } }
    }

    // MARK: - The status line

    @Test("the status line says the key not stored with its status, below every halt and above a failing way")
    func theStatusLine() {
        let notStored = MaerSyncKeyNotStored(status: Self.refused)
        #expect(MaerSyncStanding.standing(syncAcrossDevices: true, signedIn: true, keyNotStored: notStored)
                == .keyNotStored(status: Self.refused))
        #expect(MaerSyncStanding.standing(syncAcrossDevices: false, signedIn: true, keyNotStored: notStored) == .switchedOff)
        #expect(MaerSyncStanding.standing(syncAcrossDevices: true, signedIn: true, tokenRefused: true, keyNotStored: notStored)
                == .tokenRefused)
        #expect(MaerSyncStanding.standing(syncAcrossDevices: true, signedIn: true, keyChangeOpen: true, keyNotStored: notStored)
                == .keyChangeOpen)
        #expect(MaerSyncStanding.standing(syncAcrossDevices: true, signedIn: false, keyNotStored: notStored) == .notInUse)
        var failing = MaerSyncFailing()
        for minute in 0..<5 {
            failing.record(.status(500), on: "stands", at: Date(timeIntervalSince1970: Double(minute) * 3_600))
        }
        #expect(MaerSyncStanding.standing(syncAcrossDevices: true, signedIn: true, keyNotStored: notStored, failing: failing)
                == .keyNotStored(status: Self.refused))
        #expect(MaerSyncStanding.footer(standing: .keyNotStored(status: Self.refused), signedIn: true) == .serviceStands)

        let line = SourceMapSyncLine.of(.keyNotStored(status: Self.refused), host: "sync.example.test")
        #expect(line.text == ErrorSentence.keyNotStored(status: Self.refused))
        #expect(!line.connected)
        #expect(ErrorSentence.keyNotStored(status: Self.refused).hasSuffix("(\(Self.refused))"))
    }

    @Test("a round whose handshake the keychain refuses says it, keeps running, and the line ends when a way goes through")
    func theRoundsSayIt() async {
        let name = "maer-sync-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = MaerSyncCarrierTests.FakeTransport()
        let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { access }, deviceId: { "dev-a" }, defaults: defaults)
        let carrier = MaerSyncStandCarrier(session: session)
        transport.keyNotStored = errSecInteractionNotAllowed
        carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
        await carrier.refresh(by: "witness")
        #expect(session.keyNotStored == MaerSyncKeyNotStored(status: Self.refused))
        #expect(!session.halted, "not a halt: nothing waits for a person")
        let asked = transport.requests
        await carrier.refresh(by: "tick")
        #expect(transport.requests > asked, "the rounds keep asking")

        transport.keyNotStored = nil
        await carrier.refresh(by: "held")
        #expect(session.keyNotStored == nil, "the line ends when a way goes through")
    }

    /// A session over the fake transport at one address.
    private func pinnedSession(_ body: (MaerSyncSession, MaerSyncStandCarrier, MaerSyncCarrierTests.FakeTransport, URL) async -> Void) async {
        let name = "maer-sync-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let base = URL(string: "https://pin-\(UUID().uuidString).example.test")!
        let transport = MaerSyncCarrierTests.FakeTransport()
        let access = MaerSyncAccess(baseURL: base, token: "a-token")
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { access }, deviceId: { "dev-a" }, defaults: defaults)
        await body(session, MaerSyncStandCarrier(session: session), transport, base)
    }

    @Test("the line of a key not stored ends once the keychain holds the key, also when the next request fails")
    func theLineFollowsTheKeychain() async {
        await pinnedSession { session, carrier, transport, base in
            #expect(!ServiceKeyPin.hold("held-key", for: base, adding: { _ in errSecInteractionNotAllowed }))
            transport.keyNotStored = errSecInteractionNotAllowed
            carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
            await carrier.refresh(by: "witness")
            #expect(session.keyNotStored == MaerSyncKeyNotStored(status: Self.refused), "the precondition: the line stands")
            // A later handshake holds the key, and the request after it fails.
            #expect(ServiceKeyPin.hold("held-key", for: base))
            transport.keyNotStored = nil
            transport.failStatus = 500
            // A way counts as failing after the same status three times.
            for round in 0..<MaerSyncFailing.repeats { await carrier.refresh(by: "held \(round)") }
            #expect(session.keyNotStored == nil, "the line stayed over a key the keychain holds")
            #expect(session.failing.failing != nil, "the failing request is not what the page shows")
        }
    }

    @Test("while the keychain keeps the failure, another failing request leaves the line of a key not stored")
    func theLineStaysWhileTheKeychainRefuses() async {
        await pinnedSession { session, carrier, transport, base in
            #expect(!ServiceKeyPin.hold("held-key", for: base, adding: { _ in errSecInteractionNotAllowed }))
            transport.keyNotStored = errSecInteractionNotAllowed
            carrier.write(upserts: ["rss:a:1": [100, 1_000]], removing: [], by: "witness")
            await carrier.refresh(by: "witness")
            transport.keyNotStored = nil
            transport.failStatus = 500
            await carrier.refresh(by: "still refused")
            #expect(session.keyNotStored == MaerSyncKeyNotStored(status: Self.refused), "the line went while the key is not held")
        }
    }
}
#endif
