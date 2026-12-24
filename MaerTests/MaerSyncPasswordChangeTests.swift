// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Security
@testable import Maer

/// The move and the change of contract version 6, and where `feed` lives.
@MainActor
@Suite(.ownStores)
struct MaerSyncPasswordChangeTests {
    private let address = "https://v6change.example.test"
    private var base: URL { URL(string: address)! }
    /// The salt the attrappe's `/v1/salt` answers with.
    private let serviceSalt = Data(repeating: 1, count: 16)
    /// The salt this device picks for the new password in the witnesses.
    private let pickedSalt = Data(repeating: 9, count: 16)

    private func change(_ transport: MaerSyncCarrierTests.FakeTransport, current: String = "das alte passwort",
                        new: String = "ein ganz neues passwort", repeated: String? = nil,
                        salt: Data? = Data(repeating: 9, count: 16)) async -> MaerSyncSignIn.Outcome {
        await MaerSyncSignIn.changePassword(address: address, owner: "owner-a", current: current, new: new,
                                            repeated: repeated ?? new,
                                            device: "dev-a", transport: transport, freshSalt: { salt })
    }

    @Test("move (form secret): the old password travels once as current.secret, the new one only as proof, feed only from the new one")
    func theMoveSendsTheOldOnceAndKeepsFeedOfTheNew() async throws {
        let transport = MaerSyncCarrierTests.FakeTransport()
        transport.saltForm = .secret
        let outcome = await change(transport)
        #expect(outcome.signsIn(MaerSyncAccess(baseURL: base, token: "a-token"), account: "owner-a"), "\(outcome)")
        try #require(transport.passwordChanges.count == 1)
        let sent = transport.passwordChanges[0]
        #expect(sent.current == .secret("das alte passwort"), "the move is the one time the old password travels")
        let fresh = try SignInDerivation.derive(password: "ein ganz neues passwort", salt: pickedSalt, rounds: 600_000)
        #expect(sent.new == MaerSyncNewPassword(proof: Secret(fresh.proofBase64), salt: pickedSalt, rounds: 600_000))
        #expect(transport.tokenRequests == 0, "no sign-in way at all")
        // Invariant 3: feed comes from the NEW password only.
        #expect(outcome.feedKey == fresh.feed)
        let old = try SignInDerivation.derive(password: "das alte passwort", salt: serviceSalt, rounds: 600_000)
        #expect(outcome.feedKey != old.feed, "never from the password that reached the service")
        #expect(FeedKeyStore.held(for: base) == nil, "kept before the access is")
    }

    @Test("change (form proof): the current password too travels only as proof")
    func anOrdinaryChangeSendsOnlyProofs() async throws {
        let transport = MaerSyncCarrierTests.FakeTransport()
        let outcome = await change(transport)
        #expect(outcome.signsIn(MaerSyncAccess(baseURL: base, token: "a-token"), account: "owner-a"), "\(outcome)")
        let current = try SignInDerivation.derive(password: "das alte passwort", salt: serviceSalt, rounds: 600_000)
        #expect(transport.passwordChanges.first?.current == .proof(Secret(current.proofBase64)))
    }

    @Test("change: the password rule applies before anything is asked, and without randomness nothing is sent")
    func theRuleComesFirstAndNoRandomnessSendsNothing() async {
        let transport = MaerSyncCarrierTests.FakeTransport()
        #expect(await change(transport, new: "zu kurz") == .newPasswordTooShort(missing: 5))
        #expect(await change(transport, current: "das alte passwort", new: "das alte passwort") == .newPasswordSameAsCurrent)
        #expect(await change(transport, repeated: "ein ganz neues passwort!") == .newPasswordRepeatDiffers)
        #expect(transport.keyRequests == 0 && transport.saltRequests == 0, "nothing was asked")
        #expect(await change(transport, salt: nil) == .localFailure)
        #expect(await change(transport, salt: Data(count: 15)) == .localFailure, "a salt of the wrong size is no salt")
        #expect(transport.passwordChanges.isEmpty)
        #expect(FeedKeyStore.held(for: base) == nil)
    }

    @Test("sign-in: the answer brings feed from the password that travelled only as proof, and keeps nothing itself")
    func theSignInBringsFeed() async throws {
        let transport = MaerSyncCarrierTests.FakeTransport()
        let outcome = await MaerSyncSignIn.perform(address: address, owner: "owner-a", password: "ein langes passwort",
                                                   device: "dev-a", transport: transport)
        let keys = try SignInDerivation.derive(password: "ein langes passwort", salt: serviceSalt, rounds: 600_000)
        #expect(outcome.feedKey == keys.feed)
        #expect(FeedKeyStore.held(for: base) == nil, "kept before the access is")
        transport.refuseToken = true
        let refused = await MaerSyncSignIn.perform(address: address, owner: "owner-a", password: "ein langes passwort",
                                                   device: "dev-a", transport: transport)
        #expect(refused.feedKey == nil, "a refused sign-in brings one")
        #expect(FeedKeyStore.held(for: base) == nil, "a refused sign-in keeps nothing")
    }

    @Test("feed lives only on this device: not in a backup, not in the iCloud keychain; 31 bytes are none; forgetting it empties the place")
    func feedStaysOnThisDevice() throws {
        let keychain = try #require(OwnStores.current).keychain
        let feed = Data(repeating: 5, count: 32)
        FeedKeyStore.keep(feed, for: base)
        #expect(FeedKeyStore.held(for: base) == feed)
        let account = try #require(FeedKeyStore.account(for: base))
        #expect(keychain.accessible(of: account) == (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String))
        #expect(keychain.worlds(of: account) == [false], "the feed key lies in the iCloud keychain")
        FeedKeyStore.keep(Data(repeating: 5, count: 31), for: base)
        #expect(FeedKeyStore.held(for: base) == feed, "31 bytes are no feed key and overwrite nothing")
        KeychainStore.delete(forKey: account)
        #expect(FeedKeyStore.held(for: base) == nil)
        #expect(keychain.accounts.isEmpty, "\(keychain.accounts)")
    }
}
#endif
