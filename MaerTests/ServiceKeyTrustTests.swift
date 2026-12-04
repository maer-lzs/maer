// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Security
@testable import Maer

/// Holding on to a service's key: the pure rule at its edges, the holding on
/// this device and nowhere else, and the sign-in as the meeting where the
/// rule is applied. The three promises a key change stands on are each
/// driven here: it is an event and never a silent swap, the person has a way
/// to want it, and the held key does not travel.
@MainActor
struct ServiceKeyTrustTests {
    // MARK: - The rule

    @Test("nothing held is the first meeting, also an empty value")
    func nothingHeldIsAFirstMeeting() {
        #expect(ServiceKeyTrust.standing(held: nil, offered: "AAAA") == .first)
        #expect(ServiceKeyTrust.standing(held: "", offered: "AAAA") == .first)
    }

    @Test("the same fingerprint is unchanged, another is a change with both values")
    func sameIsUnchangedAndDifferentIsAChangeCarryingBoth() {
        #expect(ServiceKeyTrust.standing(held: "AAAA", offered: "AAAA") == .unchanged)
        #expect(ServiceKeyTrust.standing(held: "AAAA", offered: "BBBB") == .changed(held: "AAAA", offered: "BBBB"))
        // Compared as written: a fingerprint that differs by one letter is
        // a different key, and no normalisation sits in between.
        #expect(ServiceKeyTrust.standing(held: "AAAA", offered: "AAAB") != .unchanged)
    }

    // MARK: - The account

    @Test("the account is host and port, in lower case, without path and without slash")
    func theAccountIsHostAndPortOnly() throws {
        let plain = try #require(ServiceKeyPin.account(for: URL(string: "https://sync.example.test")!))
        #expect(plain == "serviceKeyPin:sync.example.test")
        // Case, a path, a query, a trailing slash and the scheme: none of
        // them makes it a different service.
        #expect(ServiceKeyPin.account(for: URL(string: "https://Sync.Example.test/")!) == plain)
        #expect(ServiceKeyPin.account(for: URL(string: "https://sync.example.test/v1/")!) == plain)
        #expect(ServiceKeyPin.account(for: URL(string: "https://sync.example.test?x=1")!) == plain)
        #expect(ServiceKeyPin.account(for: URL(string: "http://sync.example.test")!) == plain)
        let withPort = ServiceKeyPin.account(for: URL(string: "https://sync.example.test:8443")!)
        #expect(withPort == "serviceKeyPin:sync.example.test:8443")
        #expect(withPort != ServiceKeyPin.account(for: URL(string: "https://sync.example.test:8444")!),
                "another port is another service")
        #expect(ServiceKeyPin.account(for: URL(fileURLWithPath: "/tmp/nothing")) == nil, "no host, no account")
    }

    // MARK: - The holding

    /// The attributes of the held item as the keychain reports them.
    private func attributes(ofAccount account: String) -> [String: Any]? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: KeychainStore.service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? [String: Any]
    }

    private func freshHost() -> URL {
        URL(string: "https://\(UUID().uuidString.lowercased()).test")!
    }

    @Test("holding is device-local and not in a backup, and a hold overwrites")
    func heldOnThisDeviceOnlyAndHoldingOverwrites() throws {
        let host = freshHost()
        let account = try #require(ServiceKeyPin.account(for: host))
        defer { KeychainStore.delete(forKey: account) }
        #expect(ServiceKeyPin.read(for: host).held == nil)

        #expect(ServiceKeyPin.hold("AAAA-BBBB", for: host))
        #expect(ServiceKeyPin.read(for: host).held == "AAAA-BBBB")
        let attrs = try #require(attributes(ofAccount: account))
        // The two halves of "it does not travel": not in a backup, and not
        // in the iCloud keychain. The device link code is deliberately in a
        // backup (it is a recovery key); this is a memory of a meeting.
        #expect(attrs[kSecAttrAccessible as String] as? String
                == (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String))
        #expect((attrs[kSecAttrSynchronizable as String] as? NSNumber)?.boolValue != true)

        #expect(ServiceKeyPin.hold("CCCC-DDDD", for: host))
        #expect(ServiceKeyPin.read(for: host).held == "CCCC-DDDD", "holding is blunt; the guard is the rule, not the store")
        #expect(!ServiceKeyPin.hold("", for: host), "an empty fingerprint is not held, and the hold says so")
        #expect(ServiceKeyPin.read(for: host).held == "CCCC-DDDD", "an empty fingerprint is not held")
    }

    @Test("two hosts are two memories")
    func twoHostsAreTwoMemories() throws {
        let one = freshHost(), two = freshHost()
        defer {
            KeychainStore.delete(forKey: ServiceKeyPin.account(for: one)!)
            KeychainStore.delete(forKey: ServiceKeyPin.account(for: two)!)
        }
        #expect(ServiceKeyPin.hold("AAAA", for: one))
        #expect(ServiceKeyPin.read(for: two).held == nil)
        #expect(ServiceKeyPin.hold("BBBB", for: two))
        #expect(ServiceKeyPin.read(for: one).held == "AAAA")
    }

    /// A source fence, because a behaviour case in the simulator cannot see
    /// whether an item would reach the iCloud keychain on a device. Same
    /// construction as the fence over the device link code.
    @Test("the store never names the travel parameter and holds device-local", .needsTheSources)
    func theStoreNeverNamesTheTravelParameterAndHoldsLocally() throws {
        let door = try #require(ProjectFileIntegrityTests.sourceFiles()
            .first { $0.lastPathComponent == "ServiceKeyPin.swift" })
        // Without comment lines: the file's own comment says why the word is
        // absent, and a fence that counts the talk about a thing tore at the
        // first run on a correct build.
        let text = SyncContractFenceTests.stripped(try SourceTree.text(door))
        #expect(!text.contains("synchronizable"), "the pin store names the travel parameter")
        #expect(text.contains("ThisDeviceOnly"), "the pin store does not hold on this device only")
        #expect(text.contains("KeychainStore.save("), "it writes to the keychain at all")

        var holders: [String] = []
        for file in ProjectFileIntegrityTests.sourceFiles() {
            let body = try SourceTree.text(file)
            if body.contains("serviceKeyPin:") { holders.append(file.lastPathComponent) }
        }
        #expect(holders == ["ServiceKeyPin.swift"], "holders: \(holders.sorted())")
    }

    // MARK: - The sign-in as the meeting

    private func signIn(_ transport: MaerSyncCarrierTests.FakeTransport, at host: URL,
                        secret: String = "s", accepting: String? = nil) async -> MaerSyncSignIn.Outcome {
        await MaerSyncSignIn.perform(address: host.absoluteString, owner: "owner-a", password: secret,
                                     acceptingKey: accepting, device: "dev-a", transport: transport)
    }

    @Test("the first meeting holds the key, and BEFORE the secret travels")
    func theFirstMeetingHoldsTheKeyBeforeTheSecretTravels() async throws {
        let host = freshHost()
        let account = try #require(ServiceKeyPin.account(for: host))
        defer { KeychainStore.delete(forKey: account) }
        let transport = MaerSyncCarrierTests.FakeTransport()

        // The meeting is the handshake, and the token goes through the
        // session: so the key is held when it is met, and a wrong password
        // afterwards does not unhold the service this device talked to.
        transport.refuseToken = true
        #expect(await signIn(transport, at: host, secret: "wrong") == .refused)
        #expect(transport.keyRequests == 1, "the key was met")
        #expect(ServiceKeyPin.read(for: host).held == transport.serviceFingerprint, "held at the meeting")

        transport.refuseToken = false
        let outcome = await signIn(transport, at: host)
        #expect(outcome == .signedIn(MaerSyncAccess(baseURL: host, token: "a-token"), account: "owner-a"))
        #expect(ServiceKeyPin.read(for: host).held == transport.serviceFingerprint)

        // The ordinary case: the same key, nothing said, nothing rewritten.
        #expect(await signIn(transport, at: host) == .signedIn(MaerSyncAccess(baseURL: host, token: "a-token"), account: "owner-a"))
        #expect(ServiceKeyPin.read(for: host).held == transport.serviceFingerprint)
    }

    @Test("another key stops the sign-in, BEFORE the secret travels")
    func aDifferentKeyStopsTheSignInBeforeTheSecretTravels() async throws {
        let host = freshHost()
        let account = try #require(ServiceKeyPin.account(for: host))
        defer { KeychainStore.delete(forKey: account) }
        let transport = MaerSyncCarrierTests.FakeTransport()
        _ = await signIn(transport, at: host)
        #expect(transport.tokenRequests == 1)

        // The bytes move and the label stays: what somebody in the middle
        // would send. The change must be seen from the BYTES.
        transport.serviceKeyBytes = Data(repeating: 8, count: 32)
        let other = transport.serviceFingerprint
        #expect(other != "9ER6-Z3JE-79VH-BMG1-TNSX-1AJ2")
        #expect(await signIn(transport, at: host) == .keyChanged(held: "9ER6-Z3JE-79VH-BMG1-TNSX-1AJ2", offered: other))
        // This is the whole point of meeting before trading: the secret
        // did not go to whoever offered the new key.
        #expect(transport.tokenRequests == 1, "no token was asked for over a changed key")
        #expect(ServiceKeyPin.read(for: host).held == "9ER6-Z3JE-79VH-BMG1-TNSX-1AJ2", "the held key is untouched")

        // And the counter direction: the label moves and the bytes stay,
        // which is no change at all, because the label decides nothing.
        transport.serviceKeyBytes = Data(repeating: 7, count: 32)
        transport.serviceLabel = "ZZZZ-YYYY"
        #expect(await signIn(transport, at: host) == .signedIn(MaerSyncAccess(baseURL: host, token: "a-token"), account: "owner-a"))
        #expect(ServiceKeyPin.read(for: host).held == "9ER6-Z3JE-79VH-BMG1-TNSX-1AJ2")
    }

    @Test("the acceptance applies exactly to the accepted key and to no next one")
    func acceptanceIsForTheAcceptedKeyAndNoOther() async throws {
        let host = freshHost()
        let account = try #require(ServiceKeyPin.account(for: host))
        defer { KeychainStore.delete(forKey: account) }
        let transport = MaerSyncCarrierTests.FakeTransport()
        _ = await signIn(transport, at: host)
        transport.serviceKeyBytes = Data(repeating: 8, count: 32)
        let second = transport.serviceFingerprint

        // Accepting the offered key signs in and holds it.
        #expect(await signIn(transport, at: host, accepting: second)
                == .signedIn(MaerSyncAccess(baseURL: host, token: "a-token"), account: "owner-a"))
        #expect(ServiceKeyPin.read(for: host).held == second)
        #expect(transport.tokenRequests == 2)

        // A key that moved between the event and the answer is a new event:
        // the person accepted ONE key, not whatever comes next.
        transport.serviceKeyBytes = Data(repeating: 9, count: 32)
        let third = transport.serviceFingerprint
        #expect(await signIn(transport, at: host, accepting: second) == .keyChanged(held: second, offered: third))
        #expect(transport.tokenRequests == 2, "and the secret stayed here")
        #expect(ServiceKeyPin.read(for: host).held == second)
    }

    @Test("without a key there is no sign-in, and the two reasons carry two names")
    func withoutAKeyThereIsNoSignInAndTheTwoReasonsHaveTwoNames() async throws {
        let host = freshHost()
        let account = try #require(ServiceKeyPin.account(for: host))
        defer { KeychainStore.delete(forKey: account) }
        let transport = MaerSyncCarrierTests.FakeTransport()

        transport.keyNotMade = true
        #expect(await signIn(transport, at: host) == .serviceHasNoKey)
        transport.keyNotMade = false
        transport.keyPathAbsent = true
        #expect(await signIn(transport, at: host) == .serviceIsOlder)
        transport.keyPathAbsent = false
        transport.offline = true
        // The fake's offline is a 503: a status, so an answer and no silence.
        #expect(await signIn(transport, at: host) == .answeredWithError(status: 503))
        transport.offline = false

        #expect(transport.tokenRequests == 0, "the secret never left for a service without a key")
        #expect(ServiceKeyPin.read(for: host).held == nil)
        #expect(MaerSyncSignIn.heldKeyRead(forAddress: host.absoluteString) == ServiceKeyPin.PinRead.none)
        _ = await signIn(transport, at: host)
        #expect(MaerSyncSignIn.heldKeyRead(forAddress: host.absoluteString).held == transport.serviceFingerprint,
                "the page reads what the sign-in held")
    }
}
#endif
