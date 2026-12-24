// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Security
import Testing
@testable import Maer

/// The key of the private feeds at Mär Sync belongs to the sign-in whose
/// access stands: it comes with the new access and never stands beside
/// another one. The place of the key names the service alone, so a second
/// sign-in at the same service writes over it.
extension SignOutSuites {
@MainActor
@Suite("The feed key of a sign-in to Mär Sync", .serialized, .ownStores)
struct MaerSyncFeedKeyOfSignInTests {
    /// Where the other suites sign in, as the same account: the runners of
    /// the app follow a sign-in.
    private let service = "https://sync.example.test"
    private let owner = "probe"
    private var base: URL { URL(string: service)! }
    private let formerToken = Secret("token-\(UUID().uuidString)")
    private let formerKey = Data((0..<32).map { _ in UInt8.random(in: 0...255) })

    private func signedInBefore() throws {
        try #require(MaerSyncSignIn.store(MaerSyncAccess(baseURL: base, token: formerToken), owner: owner))
        FeedKeyStore.keep(formerKey, for: base)
        try #require(FeedKeyStore.held(for: base) == formerKey, "the precondition: the feed key stands")
    }

    /// The service takes a sign-in, or a new password.
    private func answered(changing: Bool) async -> MaerSyncSignIn.Outcome {
        let transport = MaerSyncCarrierTests.FakeTransport()
        return changing
            ? await MaerSyncSignIn.changePassword(address: service, owner: owner, current: "ein langes passwort", new: "ein anderes langes passwort",
                                                  repeated: "ein anderes langes passwort", device: "dev-a", transport: transport)
            : await MaerSyncSignIn.perform(address: service, owner: owner, password: "ein langes passwort", device: "dev-a", transport: transport)
    }

    /// What the page does with that answer.
    private func store(_ outcome: MaerSyncSignIn.Outcome) throws -> Bool {
        guard case .signedIn(let access, let account, let feed) = outcome else {
            Issue.record("the service did not take the sign-in: \(outcome)")
            return false
        }
        return MaerSyncSignIn.store(access, owner: account, feed: feed)
    }

    @Test("a keychain that does not take the new access leaves the sign-in before with its feed key", arguments: [false, true])
    func aRefusedAccessKeepsTheFormerKey(changing: Bool) async throws {
        defer { MaerSyncSignOutReadBackTests.sessionReadsTheAppAgain() }
        try signedInBefore()
        let keychain = try #require(OwnStores.current).keychain
        let outcome = await answered(changing: changing)
        keychain.refuseWrites()
        let stored = try store(outcome)
        keychain.refuseWrites(errSecSuccess)
        #expect(!stored)
        #expect(MaerSyncAccess.stored()?.token == formerToken, "the precondition: the sign-in before stands")
        #expect(FeedKeyStore.held(for: base) == formerKey, "the sign-in before lost its feed key")
    }

    @Test("a sign-in that is stored brings its feed key", arguments: [false, true])
    func aStoredSignInBringsItsKey(changing: Bool) async throws {
        defer { MaerSyncSignOutReadBackTests.sessionReadsTheAppAgain() }
        try signedInBefore()
        #expect(try store(await answered(changing: changing)))
        #expect(MaerSyncAccess.stored()?.token != formerToken)
        let held = FeedKeyStore.held(for: base)
        #expect(held != nil && held != formerKey, "the sign-in stands without its own feed key")
    }

    @Test("a token the keychain does not take gives the sign-in before its feed key back")
    func aRefusedTokenKeepsTheFormerKey() async throws {
        defer { MaerSyncSignOutReadBackTests.sessionReadsTheAppAgain() }
        try #require(MaerSyncSignIn.store(MaerSyncAccess(baseURL: base, token: formerToken), owner: owner, feed: formerKey))
        try #require(FeedKeyStore.held(for: base) == formerKey, "the precondition: the feed key counts for its own sign-in")
        guard case .signedIn(let access, let account, let feed) = await answered(changing: false) else {
            Issue.record("the service did not take the sign-in")
            return
        }
        #expect(!MaerSyncSignIn.store(access, owner: account, feed: feed, keepToken: { _ in false }))
        #expect(MaerSyncAccess.stored()?.token == formerToken)
        #expect(FeedKeyStore.held(for: base) == formerKey, "the sign-in before lost its feed key")
    }

    @Test("the mark that ties a feed key to its access is random: the same password gives another one at every sign-in")
    func theMarkSaysNothingOfTheKey() throws {
        defer { MaerSyncSignOutReadBackTests.sessionReadsTheAppAgain() }
        var marks: Set<String> = []
        for _ in 0..<2 {
            try #require(MaerSyncSignIn.store(MaerSyncAccess(baseURL: base, token: formerToken), owner: owner, feed: formerKey))
            marks.insert(try #require(MaerSyncStoredAccess.of(AppStorageKeys.maerSyncAccessRead)?.feedMark, "the access carries no mark"))
            #expect(FeedKeyStore.held(for: base) == formerKey, "the key does not count for its own sign-in")
        }
        #expect(marks.count == 2, "the mark hangs on the key or the password")
    }

    @Test("the mark of the feed key stays on this device, and a sign-out takes it along")
    func theMarkStaysHere() throws {
        defer { MaerSyncSignOutReadBackTests.sessionReadsTheAppAgain() }
        let keychain = try #require(OwnStores.current).keychain
        let place = try #require(FeedKeyStore.markAccount(for: base))
        try #require(MaerSyncSignIn.store(MaerSyncAccess(baseURL: base, token: formerToken), owner: owner, feed: formerKey))
        #expect(keychain.accessible(of: place) == (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String))
        #expect(keychain.worlds(of: place) == [false], "the mark lies in the iCloud keychain")
        MaerSyncSignIn.signOut()
        #expect(KeychainStore.read(forKey: place) == .missing)
    }

    @Test("an access without a mark is the old form: the feed key counts, also beside a mark an earlier sign-in left")
    func theOldFormCounts() throws {
        defer { MaerSyncSignOutReadBackTests.sessionReadsTheAppAgain() }
        try signedInBefore()
        FeedKeyStore.keep(formerKey, for: base, mark: UUID().uuidString)
        #expect(FeedKeyStore.held(for: base) == formerKey)
        let without = try JSONEncoder().encode(["url": service, "owner": owner, "token": formerToken.reveal()])
        #expect(try JSONDecoder().decode(MaerSyncStoredAccess.self, from: without).feedMark == nil)
    }

    @Test("wherever the app ends while a sign-in is stored, an access never stands beside the feed key of another one", arguments: 0...5)
    func anEndNeverMixes(writes: Int) async throws {
        defer { MaerSyncSignOutReadBackTests.sessionReadsTheAppAgain() }
        try signedInBefore()
        let outcome = await answered(changing: false)
        let ending = ABSStoredAccessTests.Ending(after: writes)
        _ = try KeychainCalls.$own.withValue(ending.calls(over: .current)) { try store(outcome) }
        let access = try #require(MaerSyncAccess.stored(), "nobody is signed in")
        let held = FeedKeyStore.held(for: base)
        if access.token == formerToken {
            #expect(held == formerKey, "after \(writes) writes the sign-in before stands with another feed key")
        } else {
            #expect(held != formerKey, "after \(writes) writes the new sign-in stands with the feed key of the one before")
        }
    }

    @Test("a keychain that does not take the feed key leaves the new sign-in without one, never with the one before")
    func aRefusedKeyIsNoKey() async throws {
        defer { MaerSyncSignOutReadBackTests.sessionReadsTheAppAgain() }
        try signedInBefore()
        let place = try #require(FeedKeyStore.account(for: base))
        let before = KeychainCalls.current
        var full = before
        full.add = { (($0 as NSDictionary)[kSecAttrAccount as String] as? String) == place ? errSecDiskFull : before.add($0) }
        full.update = { (($0 as NSDictionary)[kSecAttrAccount as String] as? String) == place ? errSecDiskFull : before.update($0, $1) }
        let stored = try await KeychainCalls.$own.withValue(full) { try store(await answered(changing: false)) }
        #expect(stored, "the sign-in itself was taken")
        #expect(FeedKeyStore.held(for: base) == nil, "the feed key of the sign-in before stands beside the new access")
    }
}
}
#endif
