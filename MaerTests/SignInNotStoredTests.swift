// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Security
import os
import Testing
@testable import Maer

/// A sign-in the keychain did not take says so in the form of its source,
/// for gpodder, Subsonic, Jellyfin, Mär Sync and Pinchflat as for
/// Audiobookshelf: one sentence, with the keychain's code.
@MainActor
@Suite(.ownStores)
struct SignInNotStoredTests {
    @Test("the one sentence, with the code, and Audiobookshelf says the same")
    func theOneSentence() {
        #expect(ErrorSentence.notStored(status: -25308)
                == ErrorSentence.with(String(localized: "The sign-in could not be stored in the keychain."), code: -25308))
        #expect(AuthViewModel.notStoredSentence(status: -25308) == ErrorSentence.notStored(status: -25308))
    }

    @Test("a failed write gives the sentence for its key; a write that holds, or deleting with an empty value, ends it")
    func theKeyGivesTheSentence() throws {
        let keychain = try #require(OwnStores.current).keychain
        let key = KeychainKey.gpodderPassword
        keychain.refuseWrites(errSecDiskFull)
        #expect(!KeychainStore.save("secret", forKey: key))
        #expect(KeychainStore.notStoredSentence(forKeys: ["other", key]) == ErrorSentence.notStored(status: errSecDiskFull))
        keychain.refuseWrites(errSecSuccess)
        #expect(KeychainStore.save("secret", forKey: key))
        #expect(KeychainStore.notStoredSentence(forKeys: [key]) == nil, "a write that holds ends it")
        keychain.refuseWrites(errSecDiskFull)
        #expect(!KeychainStore.save("another", forKey: key))
        #expect(KeychainStore.load(forKey: key) == "secret", "a refused write keeps the item before")
        KeychainStore.delete(forKey: key)
        #expect(KeychainStore.notStoredSentence(forKeys: [key]) == nil, "deleting ends it")
    }

    /// How the keychain refuses a sign-in to Mär Sync: everything, or only
    /// the bare token after it took the one item.
    enum Refusal: CaseIterable, Sendable { case everyWrite, theBareToken }

    @Test("a Mär Sync sign-in the keychain did not take whole reports it, keeps the former sign-in and lets nothing follow, before the token holds and after",
          arguments: Refusal.allCases)
    func maerSyncKeepsTheFormerSignIn(_ refusal: Refusal) throws {
        let own = try #require(OwnStores.current)
        let base = try #require(URL(string: "https://sync.example.test"))
        let former = MaerSyncStoredAccess(url: "https://former.example.test", owner: "owner-former", token: "t-former")
        AppStorageKeys.setMaerSyncAccess(former)
        AppStorageKeys.setMaerSyncToken("t-former")
        AppStorageKeys.maerSyncURLValue = former.url
        AppStorageKeys.maerSyncOwnerValue = former.owner
        MaerSyncSignedOutMark.set(base)
        // Another case may post the same news; this one counts its own.
        let arrived = OSAllocatedUnfairLock(initialState: 0)
        let observer = NotificationCenter.default.addObserver(forName: FeedAdoptionPending.accessArrived,
                                                              object: nil, queue: nil) { _ in
            if OwnStores.current === own { arrived.withLock { $0 += 1 } }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        /// What followed the new sign-in already.
        func followed() -> [String] {
            var steps: [String] = []
            if AppStorageKeys.maerSyncURLValue != former.url { steps.append("the address") }
            if AppStorageKeys.maerSyncOwnerValue != former.owner { steps.append("the account") }
            if !MaerSyncSignedOutMark.isSet(base) { steps.append("the mark of the sign-out") }
            if arrived.withLock({ $0 }) > 0 { steps.append("the feeds that waited") }
            if KnownServers.suggestions(for: .maerSync).contains(where: { $0.url == base.absoluteString }) { steps.append("the register") }
            return steps
        }

        var tokens: [String] = []
        if refusal == .everyWrite { own.keychain.refuseWrites() }
        let stored = MaerSyncSignIn.store(MaerSyncAccess(baseURL: base, token: "t"), owner: "owner-a", keepToken: { token in
            tokens.append(token)
            #expect(followed().isEmpty, "\(followed()) before the token holds")
            return false
        })
        #expect(!stored, "the sign-in reported a token the keychain did not take")
        #expect(tokens == (refusal == .everyWrite ? [] : ["t"]))
        #expect(followed().isEmpty, "\(followed()) without a token")
        #expect(MaerSyncStoredAccess.of(AppStorageKeys.maerSyncAccessRead) == former, "the one item is not the former one")
        #expect(KeychainStore.load(forKey: KeychainKey.maerSyncToken) == "t-former")
    }

    @Test("the move of the PodcastIndex secret keeps the old value when the keychain refuses, and says the sentence")
    func podcastIndexMoveKeepsTheOldValue() throws {
        let keychain = try #require(OwnStores.current).keychain
        AppStorageKeys.set("pi-old", for: AppStorageKeys.podcastIndexSecret)
        keychain.refuseWrites()
        #expect(AppStorageKeys.podcastIndexStoredSecret == "pi-old", "the secret is read this time")
        #expect(AppStorageKeys.string(AppStorageKeys.podcastIndexSecret) == "pi-old",
                "the old value was deleted although the keychain did not take it")
        #expect(KeychainStore.notStoredSentence(forKeys: [KeychainKey.podcastIndexSecret]) != nil, "the refusal says nothing")
        // The next read moves it.
        keychain.refuseWrites(errSecSuccess)
        #expect(AppStorageKeys.podcastIndexStoredSecret == "pi-old")
        #expect(AppStorageKeys.string(AppStorageKeys.podcastIndexSecret) == nil, "the old value stays beside the kept one")
        #expect(KeychainStore.load(forKey: KeychainKey.podcastIndexSecret) == "pi-old")
    }

    @Test("a PodcastIndex secret the keychain refused reports it and says the sentence")
    func podcastIndexSetterReportsIt() throws {
        let keychain = try #require(OwnStores.current).keychain
        keychain.refuseWrites()
        #expect(!AppStorageKeys.setPodcastIndexSecret("pi-new"), "the setter reported a secret not taken")
        #expect(KeychainStore.notStoredSentence(forKeys: [KeychainKey.podcastIndexSecret]) != nil, "the refusal says nothing")
    }

    @Test("the page of gpodder hears that the keychain refused the typed password, and no longer once a write holds")
    func gpodderHearsTheRefusal() throws {
        let keychain = try #require(OwnStores.current).keychain
        keychain.refuseWrites()
        let refused = GPodderSettingsView.keep(serverURL: "https://gp.example", username: "anna", password: "pw-gp")
        #expect(refused.refused, "the page hears nothing of a password not kept")
        #expect(refused.password == "pw-gp", "the field lost what was typed")
        keychain.refuseWrites(errSecSuccess)
        let kept = GPodderSettingsView.keep(serverURL: "https://gp.example", username: "anna", password: "pw-gp")
        #expect(!kept.refused, "a password that was kept is reported as refused")
        #expect(AppStorageKeys.gpodderStoredPassword == "pw-gp")
    }

}
#endif
