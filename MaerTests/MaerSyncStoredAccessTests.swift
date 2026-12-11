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

    private let former = MaerSyncStoredAccess(url: "https://former.example.test", owner: "owner-former", token: Secret("token-former"))
    private let fresh = MaerSyncStoredAccess(url: "https://fresh.example.test", owner: "owner-fresh", token: Secret("token-fresh"))
    /// A real sign-in signs in where the other suites do, as the same
    /// account: another account is a change of owner, and that moves the
    /// feed credentials of the next suite (`MaerSyncSignOutReadBackTests`).
    private let signIn = MaerSyncStoredAccess(url: "https://sync.example.test", owner: "probe", token: Secret("token-probe"))

    /// The state a crash leaves after the one item and the bare token of
    /// the new sign-in were written, before the address: the old address
    /// and account around the new item and token. The window the item is
    /// built for.
    private func crashAfterTheItem() {
        AppStorageKeys.maerSyncURLValue = former.url
        AppStorageKeys.maerSyncOwnerValue = former.owner
        AppStorageKeys.setMaerSyncToken(fresh.token.reveal())
        AppStorageKeys.setMaerSyncAccess(fresh)
    }

    /// The access the stored state reads as, address and token.
    private func readAccess() -> (url: String?, token: String?) {
        let access = MaerSyncAccess.stored()
        return (access?.baseURL.absoluteString, access?.token.reveal())
    }

    @Test("an older build signs in to another service beside a stale item: its sign-in holds, not the item's")
    func anOlderBuildsSignInHolds() {
        keeping {
            AppStorageKeys.setMaerSyncAccess(former)
            // The older build knows the bare token and the address only.
            AppStorageKeys.setMaerSyncToken(fresh.token.reveal())
            AppStorageKeys.maerSyncURLValue = fresh.url
            AppStorageKeys.maerSyncOwnerValue = fresh.owner
            let read = readAccess()
            #expect(read.url == fresh.url && read.token == fresh.token.reveal(), "the stale item took the access back: \(String(describing: read.url))")
            #expect(AppStorageKeys.maerSyncOwnerValue == fresh.owner, "the stale item turned the account back")
        }
    }

    @Test("an older build signs out beside a stale item: no sign-in holds")
    func anOlderBuildsSignOutHolds() {
        keeping {
            AppStorageKeys.setMaerSyncAccess(former)
            AppStorageKeys.maerSyncURLValue = former.url
            KeychainStore.delete(forKey: KeychainKey.maerSyncToken)
            #expect(MaerSyncAccess.stored() == nil, "the stale item signed in again")
        }
    }

    @Test("a crash between the item and the bare token leaves the former sign-in whole")
    func aCrashBeforeTheBareTokenKeepsTheFormer() {
        keeping {
            AppStorageKeys.maerSyncURLValue = former.url
            AppStorageKeys.maerSyncOwnerValue = former.owner
            AppStorageKeys.setMaerSyncToken(former.token.reveal())
            AppStorageKeys.setMaerSyncAccess(fresh)
            let read = readAccess()
            #expect(read.url == former.url && read.token == former.token.reveal(), "the half written sign-in counted: \(String(describing: read.url))")
        }
    }

    @Test("after a crash behind the one item the access is the new address with the new token, never the new token at the old address")
    func aCrashLeavesNoMixedAccess() {
        keeping {
            crashAfterTheItem()
            let access = MaerSyncAccess.stored()
            #expect(access?.baseURL.absoluteString == fresh.url, "the access kept the old address: \(String(describing: access?.baseURL))")
            #expect(access?.token.reveal() == fresh.token.reveal(), "the access did not take the item's token")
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
            AppStorageKeys.setMaerSyncToken(former.token.reveal())
            let access = MaerSyncAccess.stored()
            #expect(access?.baseURL.absoluteString == former.url && access?.token.reveal() == former.token.reveal())
        }
    }

    @Test("a sign-in writes the one item, and the bare token stays for older builds")
    func aSignInWritesTheItemAndTheBareToken() {
        keeping {
            let stored = MaerSyncSignIn.store(MaerSyncAccess(baseURL: URL(string: signIn.url)!, token: signIn.token), owner: signIn.owner)
            #expect(stored)
            if case .value(let secret) = AppStorageKeys.maerSyncTokenRead {
                #expect(secret.reveal() == signIn.token.reveal(), "the bare token is not the token")
            } else {
                Issue.record("no bare token for older builds")
            }
            let item: MaerSyncStoredAccess? = if case .value(let secret) = KeychainStore.read(forKey: KeychainKey.maerSyncAccess) {
                try? JSONDecoder().decode(MaerSyncStoredAccess.self, from: Data(secret.reveal().utf8))
            } else { nil }
            #expect(item == signIn, "the sign-in did not write the one item")
            MaerSyncSignedOutMark.lift(URL(string: signIn.url)!)
        }
    }

    @Test("a sign-out deletes both items")
    func aSignOutDeletesBoth() {
        keeping {
            AppStorageKeys.maerSyncURLValue = former.url
            AppStorageKeys.setMaerSyncToken(former.token.reveal())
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
