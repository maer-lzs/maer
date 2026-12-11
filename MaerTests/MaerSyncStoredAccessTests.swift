// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Address, account and token of Mär Sync are one keychain item, written
/// in one go: a crash between two writes no longer leaves a new token
/// beside an old address. The bare token stays for older builds.
@MainActor
@Suite(.serialized)
struct MaerSyncStoredAccessTests {
    /// The stored access as it was, put back afterwards: the two items, the
    /// address and the account.
    private func keeping(_ body: () -> Void) {
        let url = AppStorageKeys.maerSyncURLValue
        let owner = AppStorageKeys.maerSyncOwnerValue
        let token: String? = if case .value(let secret) = AppStorageKeys.maerSyncTokenRead { secret.reveal() } else { nil }
        let item = KeychainStore.read(forKey: KeychainKey.maerSyncAccess)
        body()
        AppStorageKeys.maerSyncURLValue = url
        AppStorageKeys.maerSyncOwnerValue = owner
        if let token { AppStorageKeys.setMaerSyncToken(token) } else { KeychainStore.delete(forKey: KeychainKey.maerSyncToken) }
        if case .value(let secret) = item { KeychainStore.save(secret.reveal(), forKey: KeychainKey.maerSyncAccess) }
        else { KeychainStore.delete(forKey: KeychainKey.maerSyncAccess) }
        MaerSyncCarriers.session.reloadAccess()
    }

    private let former = MaerSyncStoredAccess(url: "https://former.example.test", owner: "owner-former", token: "token-former")
    private let fresh = MaerSyncStoredAccess(url: "https://fresh.example.test", owner: "owner-fresh", token: "token-fresh")

    /// The state a crash leaves after the one item of the new sign-in was
    /// written and before anything else: the old address, account and
    /// bare token around the new item.
    private func crashAfterTheItem() {
        AppStorageKeys.maerSyncURLValue = former.url
        AppStorageKeys.maerSyncOwnerValue = former.owner
        AppStorageKeys.setMaerSyncToken(former.token)
        AppStorageKeys.setMaerSyncAccess(fresh)
    }

    @Test("after a crash behind the one item the access is the new address with the new token, never the new token at the old address")
    func aCrashLeavesNoMixedAccess() {
        keeping {
            crashAfterTheItem()
            let access = MaerSyncAccess.stored()
            #expect(access?.baseURL.absoluteString == fresh.url, "the access kept the old address: \(String(describing: access?.baseURL))")
            #expect(access?.token.reveal() == fresh.token, "the access did not take the item's token")
        }
    }

    @Test("after a crash behind the one item the account is the new one, and the address and account of the page follow the item")
    func theAccountAndThePageFollowTheItem() {
        keeping {
            crashAfterTheItem()
            _ = MaerSyncAccess.stored()
            #expect(AppStorageKeys.maerSyncOwnerValue == fresh.owner, "the account stayed the old one")
            #expect(AppStorageKeys.maerSyncURLValue == fresh.url, "the address of the page stayed the old one")
        }
    }

    @Test("without the item the old form holds: the bare token at the stored address")
    func theOldFormHolds() {
        keeping {
            KeychainStore.delete(forKey: KeychainKey.maerSyncAccess)
            AppStorageKeys.maerSyncURLValue = former.url
            AppStorageKeys.setMaerSyncToken(former.token)
            let access = MaerSyncAccess.stored()
            #expect(access?.baseURL.absoluteString == former.url && access?.token.reveal() == former.token)
        }
    }

    @Test("a sign-in writes the one item, and the bare token stays for older builds")
    func aSignInWritesTheItemAndTheBareToken() {
        keeping {
            let stored = MaerSyncSignIn.store(MaerSyncAccess(baseURL: URL(string: fresh.url)!, token: Secret(fresh.token)), owner: fresh.owner)
            #expect(stored)
            if case .value(let secret) = AppStorageKeys.maerSyncTokenRead {
                #expect(secret.reveal() == fresh.token, "the bare token is not the token")
            } else {
                Issue.record("no bare token for older builds")
            }
            let item: MaerSyncStoredAccess? = if case .value(let secret) = KeychainStore.read(forKey: KeychainKey.maerSyncAccess) {
                try? JSONDecoder().decode(MaerSyncStoredAccess.self, from: Data(secret.reveal().utf8))
            } else { nil }
            #expect(item == fresh, "the sign-in did not write the one item")
            MaerSyncSignedOutMark.lift(URL(string: fresh.url)!)
        }
    }

    @Test("a sign-out deletes both items")
    func aSignOutDeletesBoth() {
        keeping {
            AppStorageKeys.maerSyncURLValue = former.url
            AppStorageKeys.setMaerSyncToken(former.token)
            KeychainStore.save(String(decoding: try! JSONEncoder().encode(former), as: UTF8.self), forKey: KeychainKey.maerSyncAccess)
            _ = MaerSyncSignIn.signOut()
            #expect(KeychainStore.read(forKey: KeychainKey.maerSyncAccess) == .missing, "the sign-out left the one item")
            #expect(AppStorageKeys.maerSyncTokenRead == .missing)
            MaerSyncSignedOutMark.lift(URL(string: former.url)!)
        }
    }

    @Test("the sign-in writes the one item before the address and the account", .needsTheSources)
    func theItemComesFirst() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/MaerSyncSignIn.swift"))
        let store = try #require(text.range(of: "    static func store(_ access: MaerSyncAccess, owner: String,"))
        let body = text[store.upperBound...]
        let item = try #require(body.range(of: "keepAccess("), "the sign-in writes no one item")
        let address = try #require(body.range(of: "AppStorageKeys.maerSyncURLValue ="))
        #expect(item.lowerBound < address.lowerBound, "the address is written before the one item")
    }
}
#endif
