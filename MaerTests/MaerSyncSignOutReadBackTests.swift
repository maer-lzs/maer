// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The sign-out of Mär Sync deletes the token and the feed key once each,
/// through one seam, and reads both back. A token that stayed carries
/// nothing: not in this run, and not after a restart, where the start
/// deletes it again; only a sign-in takes the address back.
@MainActor
@Suite(.serialized, .ownStores)
struct MaerSyncSignOutReadBackTests {
    /// The address and account of the other sign-in witnesses of the host
    /// (`FeedAuthWayTests`): a sign-in of another account counts as a change
    /// of owner, and that replaces the feed credentials of the next witness.
    let base = URL(string: "https://sync.example.test")!
    let owner = "probe"

    /// The app's one session and the runners behind it are no own stores: a
    /// sign-in of a case moves them onto the case's access. Here they read
    /// the app's again. The owner of the stock stays with them.
    static func sessionReadsTheAppAgain() {
        OwnSettings.$store.withValue(nil) {
            KeychainCalls.$own.withValue(nil) {
                MaerSyncCarriers.session.reloadAccess()
                AccessFollowers.followAll(by: "witness")
            }
        }
    }

    /// Signed in at `base`, with a token and a feed key in the keychain.
    private func signIn() {
        MaerSyncSignIn.store(MaerSyncAccess(baseURL: base, token: "token-of-a"), owner: owner)
        FeedKeyStore.keep(Data(repeating: 7, count: 32), for: base)
    }

    private var feedAccount: String { FeedKeyStore.account(for: base)! }

    /// A seam that deletes every key but `keeps`, and writes down each ask.
    private func seam(keeping keeps: String?, asked: Asked) -> (String) -> Void {
        { key in
            asked.keys.append(key)
            if key != keeps { KeychainStore.delete(forKey: key) }
        }
    }

    final class Asked { var keys: [String] = [] }

    private func readBackLines(since: Date) throws -> [String] {
        try AppLogLines.library(since: since, prefix: "MAERSYNC sign-out read back")
    }

    @Test("a sign-in stores the token plainly: the keychain and the stored access read back the same value")
    func aSignInStoresTheToken() throws {
        signIn()
        defer { Self.sessionReadsTheAppAgain() }
        #expect(AppStorageKeys.maerSyncTokenRead.secret?.reveal() == "token-of-a")
        #expect(MaerSyncAccess.stored() == MaerSyncAccess(baseURL: base, token: "token-of-a"))
    }

    @Test("a sign-in stores its token, also over a service access that stands from before")
    func aSignInOverALeftoverAccess() throws {
        try #require(AppStorageKeys.setMaerSyncAccess(MaerSyncStoredAccess(url: "https://other.example.test", owner: "other", token: "token-of-other")))
        try #require(AppStorageKeys.setMaerSyncToken("token-of-other"))
        try #require(MaerSyncAccess.stored()?.token == "token-of-other", "the precondition: the other access stands")
        try aSignInStoresTheToken()
    }

    @Test("a token the seam leaves standing is read back as standing, in the result and in the log")
    func aTokenThatStaysIsReadBack() throws {
        signIn()
        defer { Self.sessionReadsTheAppAgain() }
        let since = Date()
        let readBack = MaerSyncSignIn.signOut(delete: seam(keeping: KeychainKey.maerSyncToken, asked: Asked()))
        #expect(readBack == MaerSyncSignOutReadBack(token: .stands, feedKey: .gone), "\(readBack)")
        let lines = try readBackLines(since: since)
        #expect(lines.contains { $0.contains("token=stands") && $0.contains("feedKey=gone") }, "the line: \(lines)")
    }

    @Test("the read back of a sign-out says it when the keychain kept the one item of the access")
    func theReadBackKnowsTheItem() throws {
        signIn()
        defer { Self.sessionReadsTheAppAgain() }
        let readBack = MaerSyncSignIn.signOut(delete: seam(keeping: KeychainKey.maerSyncAccess, asked: Asked()))
        #expect(readBack.access == .stands, "an item the keychain kept read back as gone")
    }

    @Test("a sign-out asks the seam for the one item of the access, the token, the feed key and its mark once each, and for nothing else")
    func aSignOutDeletesEachKeyOnce() throws {
        signIn()
        defer { Self.sessionReadsTheAppAgain() }
        let asked = Asked()
        MaerSyncSignIn.signOut(delete: seam(keeping: nil, asked: asked))
        let mark = try #require(FeedKeyStore.markAccount(for: base))
        #expect(asked.keys.sorted() == [KeychainKey.maerSyncAccess, KeychainKey.maerSyncToken, feedAccount, mark].sorted(), "\(asked.keys)")
        #expect(AppStorageKeys.maerSyncURLValue == base.absoluteString, "the address stays for the next sign-in")
        #expect(AppStorageKeys.maerSyncOwnerValue == owner, "the account stays for the next sign-in")
    }

    @Test("a clean sign-out reads both keys back as gone")
    func aCleanSignOutReadsGone() throws {
        signIn()
        defer { Self.sessionReadsTheAppAgain() }
        let since = Date()
        #expect(MaerSyncSignIn.signOut() == MaerSyncSignOutReadBack(token: .gone, feedKey: .gone))
        let lines = try readBackLines(since: since)
        #expect(lines.contains { $0.contains("token=gone") && $0.contains("feedKey=gone") }, "the line: \(lines)")
    }

    @Test("the sign-out deletes its keys only through the seam: one that deletes nothing leaves all three standing")
    func theTokenGoesOnlyThroughTheSeam() throws {
        signIn()
        defer { Self.sessionReadsTheAppAgain() }
        let keychain = try #require(OwnStores.current).keychain
        let keys = [KeychainKey.maerSyncAccess, KeychainKey.maerSyncToken, feedAccount]
        try #require(Set(keychain.accounts).isSuperset(of: keys), "the precondition: \(keychain.accounts)")
        let readBack = MaerSyncSignIn.signOut(delete: { _ in })
        #expect(readBack == MaerSyncSignOutReadBack(token: .stands, feedKey: .stands, access: .stands), "\(readBack)")
        #expect(Set(keychain.accounts).isSuperset(of: keys), "a key was deleted behind the seam: \(keychain.accounts)")
    }

    @Test("a token that stayed carries nothing in this run")
    func aStandingTokenCarriesNothing() throws {
        signIn()
        defer { Self.sessionReadsTheAppAgain() }
        MaerSyncSignIn.signOut(delete: seam(keeping: KeychainKey.maerSyncToken, asked: Asked()))
        try #require(KeychainStore.load(forKey: KeychainKey.maerSyncToken) == "token-of-a", "the precondition: the token stayed")
        #expect(MaerSyncAccess.stored() == nil, "the stored access is whole again with the token that stayed")
        #expect(MaerSyncCarriers.session.access == nil, "the session carries with the token that stayed")
    }

    @Test("after a sign-out with a token that stayed, the next sign-in takes its own token")
    func theNextSignInStartsClean() throws {
        signIn()
        defer { Self.sessionReadsTheAppAgain() }
        MaerSyncSignIn.signOut(delete: seam(keeping: KeychainKey.maerSyncToken, asked: Asked()))
        MaerSyncSignIn.store(MaerSyncAccess(baseURL: base, token: "token-of-b"), owner: owner)
        #expect(MaerSyncAccess.stored()?.token == "token-of-b")
        #expect(MaerSyncCarriers.session.access?.token == "token-of-b", "the sign-in did not lift the sign-out")
    }

    @Test("a token that stayed stays out after a restart: the start deletes it again and reads back, no session takes it")
    func aStandingTokenStaysOutAfterARestart() throws {
        signIn()
        defer { Self.sessionReadsTheAppAgain() }
        MaerSyncSignIn.signOut(delete: seam(keeping: KeychainKey.maerSyncToken, asked: Asked()))
        // The restart: a new session over the keychain as it stands.
        let transport = MaerSyncCarrierTests.FakeTransport()
        let restarted = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                        access: { MaerSyncAccess.stored() }, deviceId: { "dev-a" }, defaults: AppStorageKeys.store)
        #expect(restarted.access == nil, "after the restart the session takes the token that stayed")
        // The start deletes again; a seam that still keeps it reads back as standing.
        let still = MaerSyncSignIn.repeatSignOutAtStart(delete: seam(keeping: KeychainKey.maerSyncToken, asked: Asked()))
        #expect(still?.token == .stands, "\(String(describing: still))")
        #expect(MaerSyncAccess.stored() == nil)
        let cleared = MaerSyncSignIn.repeatSignOutAtStart()
        #expect(cleared?.token == .gone, "\(String(describing: cleared))")
        #expect(KeychainStore.read(forKey: KeychainKey.maerSyncToken) == .missing)
        #expect(transport.requests == 0, "a request went out with the token that stayed")
    }
}
#endif
