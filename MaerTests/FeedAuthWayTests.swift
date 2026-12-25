// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Security
@testable import Maer

/// The feed credentials travel over exactly one way. Before: `write` asked
/// only the switch, so with a service set up every credential went to the
/// service AND to Apple's iCloud keychain. Now the way is the carrier
/// factories' question (a service access, else the switch), and the sign-in
/// and the sign-out rewrite what is held so no twin stays on the way that
/// is no longer taken. Each case has a keychain and settings of its own.
@Suite(.ownStores)
struct FeedAuthWayTests {
    /// Every item under an account across both worlds, each with whether
    /// it travels (the `synchronizable` attribute). Two entries are the
    /// twin; none means no such item.
    private func places(account: String) -> [Bool] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: KeychainStore.service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        let answer = KeychainCalls.current.copy(query as CFDictionary)
        guard answer.status == errSecSuccess, let items = answer.result as? [[String: Any]] else { return [] }
        return items.map { attrs in
            if let flag = attrs[kSecAttrSynchronizable as String] as? Bool { return flag }
            return (attrs[kSecAttrSynchronizable as String] as? Int) == 1
        }
    }

    /// Whether the ONE item of a feed travels; nil when there is none or a twin.
    private func travels(feedKey: String) -> Bool? {
        let found = places(account: "feedAuth.\(feedKey)")
        return found.count == 1 ? found[0] : nil
    }

    /// The save moves an item instead of losing it: the new place stands
    /// before the other world is cleared, a failed add leaves the old item
    /// where it was, and the same place is updated, never doubled.
    @Test("save establishes the new place before it clears the old one; a failed add leaves the old entry in place")
    func saveMovesAndNeverLoses() {
        let key = "test.way"
        #expect(KeychainStore.save("v1", forKey: key, synchronizable: true))
        #expect(places(account: key) == [true], "the precondition: one item, travelling")

        // The add fails: nothing is lost, the old item stays at its place.
        #expect(!KeychainStore.save("v2", forKey: key, synchronizable: false, adding: { _ in errSecInternalError }))
        #expect(KeychainStore.load(forKey: key) == "v1", "a failed move keeps the old secret readable")
        #expect(places(account: key) == [true], "and at its old place")

        // The move: the new place stands, the twin in the other world is gone.
        #expect(KeychainStore.save("v2", forKey: key, synchronizable: false))
        #expect(KeychainStore.load(forKey: key) == "v2")
        #expect(places(account: key) == [false], "one item, local, no twin")

        // Same key, same place: updated, not doubled.
        #expect(KeychainStore.save("v3", forKey: key, synchronizable: false))
        #expect(KeychainStore.load(forKey: key) == "v3")
        #expect(places(account: key) == [false])
        // And back to travelling, again one item.
        #expect(KeychainStore.save("v4", forKey: key, synchronizable: true))
        #expect(places(account: key) == [true])
    }

    /// The whole way: with the switch on and no service a credential
    /// travels; at the sign-in this device keeps one of its own beside the
    /// shared one and writes new ones here; the sign-out brings them to
    /// Apple. The moments are never touched.
    @Test("after the sign-in the credentials here are own items, the sign-out brings them back to Apple; no moment is lost") @MainActor
    func signInAndSignOutRewriteTheCredentials() throws {
        let defaults = AppStorageKeys.store
        defaults.set(true, forKey: AppStorageKeys.podcastICloudSync)
        try #require(AppStorageKeys.syncAcrossDevicesEnabled, "the precondition: the switch is on")
        // The app's one session read the access of this case.
        defer { MaerSyncCarriers.session.reloadAccess() }
        let first = "way-first", second = "way-second"
        func both(_ feedKey: String) -> Bool { places(account: "feedAuth.\(feedKey)").sorted { !$0 && $1 } == [false, true] }

        // Without a service: the credential travels over Apple.
        PodcastFeedAuth.set(feedKey: first, user: "u1", password: "p1", now: Date(timeIntervalSince1970: 1_700_000_000), defaults: defaults)
        try #require(travels(feedKey: first) == true, "the precondition: with the switch on and no service the item is synchronizable")
        let stampsBefore = defaults.dictionary(forKey: PodcastFeedAuth.stampsKey) as? [String: Double]

        // The sign-in stores the access: an own item stands beside the shared one.
        MaerSyncSignIn.store(MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "probe-token"), owner: "probe")
        #expect(MaerSyncAccess.stored() != nil)
        #expect(both(first), "after the sign-in an own item stands beside the shared one")
        #expect(PodcastFeedAuth.credentials(feedKey: first).map { $0.user + $0.password } == "u1p1", "the secret is the same")
        #expect(defaults.dictionary(forKey: PodcastFeedAuth.stampsKey) as? [String: Double] == stampsBefore, "no moment moved")
        // A credential written WITH the service stays local (a).
        PodcastFeedAuth.set(feedKey: second, user: "u2", password: "p2", defaults: defaults)
        #expect(travels(feedKey: second) == false, "with a service nothing of this class travels over Apple")

        // The sign-out is the way back: the switch is on, so both go to Apple (c).
        MaerSyncSignIn.signOut()
        #expect(MaerSyncAccess.stored() == nil)
        #expect(travels(feedKey: first) == true && travels(feedKey: second) == true, "after the sign-out the credentials travel over Apple again")
        #expect(PodcastFeedAuth.credentials(feedKey: second).map { $0.user + $0.password } == "u2p2")

        // The third edge, the switch: off keeps own items beside the shared
        // ones, on leaves one item again, and with a service on it stays as off.
        defaults.set(false, forKey: AppStorageKeys.podcastICloudSync)
        SharedKeychain.followWay(by: "switch")
        #expect(both(first) && both(second), "switch off: an own item beside the shared one")
        defaults.set(true, forKey: AppStorageKeys.podcastICloudSync)
        SharedKeychain.followWay(by: "switch")
        #expect(travels(feedKey: first) == true && travels(feedKey: second) == true, "switch on without a service: travelling")
        MaerSyncSignIn.store(MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "probe-token"), owner: "probe")
        SharedKeychain.followWay(by: "switch")
        #expect(both(first) && both(second), "switch on with a service: as off")
        MaerSyncSignIn.signOut()
    }
}
#endif
