// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Address, account and token of Mär Sync are one keychain item, written
/// in one go: a crash between two writes leaves no new token beside an old
/// address. The bare token stays for older builds.
///
/// Serialized, because a sign-in and a sign-out tell the one session of the
/// app to read its access again.
@MainActor
@Suite(.serialized, .ownStores)
struct MaerSyncStoredAccessTests {
    private let former = MaerSyncStoredAccess(url: "https://former.example.test", owner: "owner-former", token: Secret("token-former"))
    private let fresh = MaerSyncStoredAccess(url: "https://fresh.example.test", owner: "owner-fresh", token: Secret("token-fresh"))
    /// A real sign-in signs in where the other suites do, as the same
    /// account: the runners of the app follow it, and another account is a
    /// change of owner for them.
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

    /// The app's session read this case's access. It reads again once the
    /// access is gone, so it holds none after the case.
    private func leaveTheSessionSignedOut() {
        KeychainStore.delete(forKey: KeychainKey.maerSyncAccess)
        KeychainStore.delete(forKey: KeychainKey.maerSyncToken)
        MaerSyncCarriers.session.reloadAccess()
    }

    @Test("an older build signs in to another service beside a stale item: its sign-in holds, not the item's")
    func anOlderBuildsSignInHolds() {
        AppStorageKeys.setMaerSyncAccess(former)
        // The older build knows the bare token and the address only.
        AppStorageKeys.setMaerSyncToken(fresh.token.reveal())
        AppStorageKeys.maerSyncURLValue = fresh.url
        AppStorageKeys.maerSyncOwnerValue = fresh.owner
        let read = readAccess()
        #expect(read.url == fresh.url && read.token == fresh.token.reveal(), "the stale item took the access back: \(String(describing: read.url))")
        #expect(AppStorageKeys.maerSyncOwnerValue == fresh.owner, "the stale item turned the account back")
    }

    @Test("an older build signs out beside a stale item: no sign-in holds")
    func anOlderBuildsSignOutHolds() {
        AppStorageKeys.setMaerSyncAccess(former)
        AppStorageKeys.maerSyncURLValue = former.url
        #expect(AppStorageKeys.maerSyncTokenRead == .missing, "the precondition: the older build took the bare token")
        #expect(MaerSyncAccess.stored() == nil, "the stale item signed in again")
    }

    @Test("a crash between the item and the bare token leaves the former sign-in whole")
    func aCrashBeforeTheBareTokenKeepsTheFormer() {
        AppStorageKeys.maerSyncURLValue = former.url
        AppStorageKeys.maerSyncOwnerValue = former.owner
        AppStorageKeys.setMaerSyncToken(former.token.reveal())
        AppStorageKeys.setMaerSyncAccess(fresh)
        let read = readAccess()
        #expect(read.url == former.url && read.token == former.token.reveal(), "the half written sign-in counted: \(String(describing: read.url))")
    }

    @Test("after a crash behind the one item the access is the new address with the new token, never the new token at the old address")
    func aCrashLeavesNoMixedAccess() {
        crashAfterTheItem()
        let access = MaerSyncAccess.stored()
        #expect(access?.baseURL.absoluteString == fresh.url, "the access kept the old address: \(String(describing: access?.baseURL))")
        #expect(access?.token.reveal() == fresh.token.reveal(), "the access did not take the item's token")
    }

    @Test("after a crash behind the one item the account is the new one, and the address and account of the page follow the item")
    func theAccountAndThePageFollowTheItem() {
        crashAfterTheItem()
        _ = MaerSyncAccess.stored()
        #expect(AppStorageKeys.maerSyncOwnerValue == fresh.owner, "the account stayed the old one")
        #expect(AppStorageKeys.maerSyncURLValue == fresh.url, "the address of the page stayed the old one")
    }

    @Test("without the item the old form holds: the bare token at the stored address")
    func theOldFormHolds() {
        AppStorageKeys.maerSyncURLValue = former.url
        AppStorageKeys.setMaerSyncToken(former.token.reveal())
        let access = MaerSyncAccess.stored()
        #expect(access?.baseURL.absoluteString == former.url && access?.token.reveal() == former.token.reveal())
    }

    @Test("a sign-in writes the one item, and the bare token stays for older builds")
    func aSignInWritesTheItemAndTheBareToken() throws {
        defer { leaveTheSessionSignedOut() }
        let stored = MaerSyncSignIn.store(MaerSyncAccess(baseURL: try #require(URL(string: signIn.url)), token: signIn.token), owner: signIn.owner)
        #expect(stored)
        #expect(AppStorageKeys.maerSyncTokenRead.secret?.reveal() == signIn.token.reveal(), "no bare token for older builds")
        let kept = try #require(KeychainStore.read(forKey: KeychainKey.maerSyncAccess).secret, "the sign-in did not write the one item")
        let item = try JSONDecoder().decode(MaerSyncStoredAccess.self, from: Data(kept.reveal().utf8))
        #expect(item == signIn)
    }

    @Test("a sign-out deletes both items")
    func aSignOutDeletesBoth() {
        defer { leaveTheSessionSignedOut() }
        AppStorageKeys.maerSyncURLValue = former.url
        AppStorageKeys.maerSyncOwnerValue = former.owner
        AppStorageKeys.setMaerSyncToken(former.token.reveal())
        AppStorageKeys.setMaerSyncAccess(former)
        #expect(MaerSyncAccess.stored() != nil, "the precondition: signed in")
        _ = MaerSyncSignIn.signOut()
        #expect(KeychainStore.read(forKey: KeychainKey.maerSyncAccess) == .missing, "the sign-out left the one item")
        #expect(AppStorageKeys.maerSyncTokenRead == .missing)
    }

    @Test("a sign-in writes the one item, then the bare token, and only then the address and the account")
    func theItemComesFirst() throws {
        defer { leaveTheSessionSignedOut() }
        AppStorageKeys.maerSyncURLValue = former.url
        AppStorageKeys.maerSyncOwnerValue = former.owner
        var written: [String] = []
        func note(_ what: String) { written.append("\(what) at \(AppStorageKeys.maerSyncURLValue) of \(AppStorageKeys.maerSyncOwnerValue)") }
        let stored = MaerSyncSignIn.store(
            MaerSyncAccess(baseURL: try #require(URL(string: signIn.url)), token: signIn.token), owner: signIn.owner,
            keepAccess: { note("item"); return AppStorageKeys.setMaerSyncAccess($0) },
            keepToken: { note("token"); return AppStorageKeys.setMaerSyncToken($0) })
        #expect(stored)
        #expect(written == ["item at \(former.url) of \(former.owner)", "token at \(former.url) of \(former.owner)"])
        #expect(AppStorageKeys.maerSyncURLValue == signIn.url && AppStorageKeys.maerSyncOwnerValue == signIn.owner)
    }
}
#endif
