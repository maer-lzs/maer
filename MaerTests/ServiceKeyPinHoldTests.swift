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
struct ServiceKeyPinHoldTests {
    /// The keychain refuses the add, as a locked device does.
    nonisolated private static let refuse: @Sendable (CFDictionary) -> OSStatus = { _ in errSecInteractionNotAllowed }
    private static let refused = Int(errSecInteractionNotAllowed)

    private func freshHost() -> URL {
        URL(string: "https://\(UUID().uuidString.lowercased()).test")!
    }

    private func source(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent(path)))
    }

    /// A function's body from its signature to its end.
    private func body(of signature: String, in text: String) throws -> Substring {
        let start = try #require(text.range(of: signature), "no \(signature)")
        let end = try #require(text[start.upperBound...].range(of: "\n    }\n"))
        return text[start.upperBound..<end.lowerBound]
    }

    // MARK: - The hold

    @Test("a hold the keychain refuses says false, and no key is held; so does an empty one and one without an account")
    func aRefusedHoldSaysSo() throws {
        let host = freshHost()
        let account = try #require(ServiceKeyPin.account(for: host))
        defer { KeychainStore.delete(forKey: account) }
        #expect(!ServiceKeyPin.hold("AAAA-BBBB", for: host, adding: Self.refuse))
        #expect(ServiceKeyPin.read(for: host) == .none, "nothing was held")
        #expect(ServiceKeyPin.failedStatus(for: host) == errSecInteractionNotAllowed, "the status is kept for the sentence")
        #expect(!ServiceKeyPin.hold("", for: host), "an empty fingerprint holds nothing")
        #expect(!ServiceKeyPin.hold("AAAA-BBBB", for: URL(fileURLWithPath: "/tmp/nothing")), "no host, no account, nothing held")
        #expect(ServiceKeyPin.hold("AAAA-BBBB", for: host), "the same hold the keychain takes says so")
        #expect(ServiceKeyPin.failedStatus(for: host) == nil)
    }

    @Test("Fence: the hold reads the keychain's answer and says pinned only after a write", .needsTheSources)
    func pinnedOnlyAfterAWrite() throws {
        let hold = try body(of: "static func hold(", in: try source("Sources/Networking/ServiceKeyPin.swift"))
        #expect(!hold.contains("_ = KeychainStore.save("), "the hold discards the keychain's answer")
        let refused = try #require(hold.range(of: "return false"), "the hold never says false")
        let pinned = try #require(hold.range(of: "service key pinned"))
        #expect(refused.upperBound <= pinned.lowerBound, "pinned is said before the answer is read")
    }

    @Test("Fence: no caller discards what the hold says, and there are three", .needsTheSources)
    func noCallerDiscardsTheHold() throws {
        var calls: [String] = []
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let text = SyncContractFenceTests.stripped(try SourceTree.text(file))
            for line in text.components(separatedBy: "\n") where line.contains("ServiceKeyPin.hold(") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                calls.append(file.lastPathComponent)
                #expect(!trimmed.hasPrefix("_ ="), "\(file.lastPathComponent) discards the hold: \(trimmed)")
                #expect(!trimmed.hasPrefix("ServiceKeyPin.hold("), "\(file.lastPathComponent) discards the hold: \(trimmed)")
            }
        }
        #expect(calls.sorted() == ["MaerSyncSignIn.swift", "MaerSyncSignIn.swift", "MaerSyncTunnel.swift"], "callers: \(calls.sorted())")
    }

    // MARK: - The sign-in

    @Test("a sign-in whose key the keychain refuses stops at the meeting: no salt, no token, the status in its result")
    func theSignInStopsBeforeThePassword() async throws {
        let host = freshHost()
        let account = try #require(ServiceKeyPin.account(for: host))
        defer { KeychainStore.delete(forKey: account) }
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
        let account = try #require(ServiceKeyPin.account(for: host))
        defer { KeychainStore.delete(forKey: account) }
        let transport = MaerSyncCarrierTests.FakeTransport()
        let outcome = await MaerSyncSignIn.changePassword(address: host.absoluteString, owner: "owner-a",
                                                          current: "old-password-1", new: "new-password-22",
                                                          repeated: "new-password-22", device: "dev-a",
                                                          transport: transport, pinAdding: Self.refuse)
        #expect(outcome == .keyPinNotStored(status: errSecInteractionNotAllowed))
        #expect(transport.saltRequests == 0)
        #expect(transport.tokenRequests == 0)
    }

    @Test("Fence: the meeting returns the result right after a hold that failed", .needsTheSources)
    func theMeetingStops() throws {
        let meet = try body(of: "private static func meet(", in: try source("Sources/Networking/MaerSyncSignIn.swift"))
        let hold = try #require(meet.range(of: "ServiceKeyPin.hold("))
        let stop = try #require(meet.range(of: "return .keyPinNotStored(status:"), "the meeting goes on after a failed hold")
        let proceed = try #require(meet.range(of: "case .proceed"))
        #expect(hold.upperBound <= stop.lowerBound && stop.upperBound <= proceed.lowerBound)
    }

    // MARK: - The acceptance

    @Test("accepting a new key the keychain refuses says false and leaves the held key")
    func theAcceptanceSaysSo() throws {
        let host = freshHost()
        let account = try #require(ServiceKeyPin.account(for: host))
        defer { KeychainStore.delete(forKey: account) }
        #expect(ServiceKeyPin.hold("AAAA-BBBB", for: host))
        #expect(!MaerSyncSignIn.acceptKey("CCCC-DDDD", forAddress: host.absoluteString, pinAdding: Self.refuse))
        #expect(ServiceKeyPin.read(for: host).held == "AAAA-BBBB", "the held key stays")
    }

    @Test("Fence: the acceptance carries the account over only after a hold, and the page reads its answer", .needsTheSources)
    func theAcceptanceCarriesOnlyAfterAHold() throws {
        let accept = try body(of: "static func acceptKey(", in: try source("Sources/Networking/MaerSyncSignIn.swift"))
        let hold = try #require(accept.range(of: "ServiceKeyPin.hold("))
        let stop = try #require(accept[hold.upperBound...].range(of: "return false"), "the acceptance goes on after a failed hold")
        let carry = try #require(accept.range(of: "carryIdentity("))
        let reload = try #require(accept.range(of: "reloadAccess()"))
        #expect(hold.upperBound <= stop.lowerBound && stop.upperBound <= carry.lowerBound && stop.upperBound <= reload.lowerBound)

        let page = try source("Sources/Views/MaerSyncSettingsView.swift")
        #expect(!page.contains("_ = MaerSyncSignIn.acceptKey("), "the page discards the acceptance")
        #expect(page.contains("ErrorSentence.keyNotStored(status:"), "the page does not say the sentence")
        #expect(page.contains("case .keyPinNotStored(let status):"), "the sign-in result has no sentence")
        #expect(page.contains("ErrorSentence.keyNotStoredAtSignIn(status:"), "the sign-in does not say its sentence")
        #expect(page.contains("case .keyNotStored(let status):"), "the status line has no sentence")
    }

    // MARK: - The tunnel

    @Test("a handshake whose first key the keychain refuses throws with the status and opens nothing")
    func theHandshakeDoesNotOpen() async throws {
        let base = freshHost()
        let account = try #require(ServiceKeyPin.account(for: base))
        defer { KeychainStore.delete(forKey: account) }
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
        let account = try #require(ServiceKeyPin.account(for: base))
        defer { KeychainStore.delete(forKey: account) }
        let service = MaerSyncTunnelTests.FakeService()
        await service.set { _, _, _ in (200, ["ETag": "1"], Data()) }
        let adds = Counter()
        let counting: @Sendable (CFDictionary) -> OSStatus = { item in adds.bump(); return SecItemAdd(item, nil) }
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

    /// A session over the fake transport at one address, and the pin's
    /// keychain record of that address cleared afterwards.
    private func pinnedSession(_ body: (MaerSyncSession, MaerSyncStandCarrier, MaerSyncCarrierTests.FakeTransport, URL) async -> Void) async {
        let name = "maer-sync-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let base = URL(string: "https://pin-\(UUID().uuidString).example.test")!
        defer { if let account = ServiceKeyPin.account(for: base) { KeychainStore.delete(forKey: account) } }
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
