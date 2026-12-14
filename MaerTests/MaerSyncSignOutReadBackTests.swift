// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import OSLog
import Testing
@testable import Maer

/// The sign-out of Mär Sync deletes the token and the feed key once each,
/// through one seam, and reads both back. A token that stayed carries
/// nothing: not in this run, and not after a restart, where the start
/// deletes it again; only a sign-in takes the address back.
@MainActor
@Suite(.serialized)
struct MaerSyncSignOutReadBackTests {
    /// The address and account of the other sign-in witnesses of the host
    /// (`FeedAuthWayTests`): a sign-in of another account counts as a change
    /// of owner, and that replaces the feed credentials of the next witness.
    let base = URL(string: "https://sync.example.test")!
    let owner = "probe"

    /// The host's own access, put back afterwards, with the mark of this
    /// case's address lifted.
    final class Stand {
        let url = AppStorageKeys.maerSyncURLValue
        let owner = AppStorageKeys.maerSyncOwnerValue
        let token = AppStorageKeys.maerSyncTokenRead.secret?.reveal() ?? ""
        func restore(_ base: URL) {
            if let account = FeedKeyStore.account(for: base) { KeychainStore.delete(forKey: account) }
            MaerSyncSignedOutMark.lift(base)
            AppStorageKeys.maerSyncURLValue = url
            AppStorageKeys.maerSyncOwnerValue = owner
            AppStorageKeys.setMaerSyncToken(token)
            // The one item of the access a sign-in here wrote goes too.
            AppStorageKeys.setMaerSyncAccess(nil)
            MaerSyncCarriers.session.reloadAccess()
        }
    }

    /// Signed in at `base`, with a token and a feed key in the keychain.
    private func signedIn() throws -> Stand {
        let stand = Stand()
        try #require(MaerSyncAccess.stored() == nil, "the test host carries a service access")
        MaerSyncSignIn.store(MaerSyncAccess(baseURL: base, token: "token-of-a"), owner: owner)
        FeedKeyStore.keep(Data(repeating: 7, count: 32), for: base)
        return stand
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
        let logStore = try OSLogStore(scope: .currentProcessIdentifier)
        return try logStore.getEntries(at: logStore.position(date: since)).compactMap { $0 as? OSLogEntryLog }
            .filter { $0.subsystem == AppLogSubsystem.value && $0.category == "library" }
            .map(\.composedMessage).filter { $0.hasPrefix("MAERSYNC sign-out read back") }
    }

    @Test("a sign-in stores the token plainly: the keychain and the stored access read back the same value")
    func aSignInStoresTheToken() throws {
        let stand = try signedIn()
        defer { stand.restore(base) }
        #expect(AppStorageKeys.maerSyncTokenRead.secret?.reveal() == "token-of-a")
        #expect(MaerSyncAccess.stored() == MaerSyncAccess(baseURL: base, token: "token-of-a"))
    }

    @Test("a sign-in stores its token, also over a service access an earlier run left in the app's store")
    func aSignInOverALeftoverAccess() async throws {
        try await Leftover.maerSyncAccess { try aSignInStoresTheToken() }
    }

    @Test("a token the seam leaves standing is read back as standing, in the result and in the log")
    func aTokenThatStaysIsReadBack() throws {
        let stand = try signedIn()
        defer { stand.restore(base) }
        let since = Date()
        let readBack = MaerSyncSignIn.signOut(delete: seam(keeping: KeychainKey.maerSyncToken, asked: Asked()))
        #expect(readBack == MaerSyncSignOutReadBack(token: .stands, feedKey: .gone), "\(readBack)")
        let lines = try readBackLines(since: since)
        #expect(lines.contains { $0.contains("token=stands") && $0.contains("feedKey=gone") }, "the line: \(lines)")
    }

    @Test("the read back of a sign-out says it when the keychain kept the one item of the access")
    func theReadBackKnowsTheItem() throws {
        let stand = try signedIn()
        defer { stand.restore(base) }
        let readBack = MaerSyncSignIn.signOut(delete: seam(keeping: KeychainKey.maerSyncAccess, asked: Asked()))
        #expect(readBack.access == .stands, "an item the keychain kept read back as gone")
    }

    @Test("a sign-out asks the seam for the one item of the access, the token and the feed key once each, and for nothing else")
    func aSignOutDeletesEachKeyOnce() throws {
        let stand = try signedIn()
        defer { stand.restore(base) }
        let asked = Asked()
        MaerSyncSignIn.signOut(delete: seam(keeping: nil, asked: asked))
        #expect(asked.keys.sorted() == [KeychainKey.maerSyncAccess, KeychainKey.maerSyncToken, feedAccount].sorted(), "\(asked.keys)")
        #expect(AppStorageKeys.maerSyncURLValue == base.absoluteString, "the address stays for the next sign-in")
        #expect(AppStorageKeys.maerSyncOwnerValue == owner, "the account stays for the next sign-in")
    }

    @Test("a clean sign-out reads both keys back as gone")
    func aCleanSignOutReadsGone() throws {
        let stand = try signedIn()
        defer { stand.restore(base) }
        let since = Date()
        #expect(MaerSyncSignIn.signOut() == MaerSyncSignOutReadBack(token: .gone, feedKey: .gone))
        let lines = try readBackLines(since: since)
        #expect(lines.contains { $0.contains("token=gone") && $0.contains("feedKey=gone") }, "the line: \(lines)")
    }

    @Test("Fence: the sign-out deletes its keys only through the seam", .needsTheSources)
    func theTokenGoesOnlyThroughTheSeam() throws {
        let source = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/MaerSyncSignIn.swift"))
        // The body only: the signature names the default of the seam.
        let head = try #require(source.range(of: "static func signOut("))
        let open = try #require(source.range(of: "-> MaerSyncSignOutReadBack {", range: head.upperBound..<source.endIndex))
        let signOut = try #require(String(source[open.upperBound...]).components(separatedBy: "\n    }\n").first)
        #expect(!signOut.contains("setMaerSyncToken(\"\")"), "the token deleted behind the seam")
        #expect(!signOut.contains("KeychainStore.delete("), "a key deleted behind the seam")
        #expect(!signOut.contains("FeedKeyStore.forget("), "the feed key deleted behind the seam")
    }

    @Test("a token that stayed carries nothing in this run")
    func aStandingTokenCarriesNothing() throws {
        let stand = try signedIn()
        defer { stand.restore(base) }
        MaerSyncSignIn.signOut(delete: seam(keeping: KeychainKey.maerSyncToken, asked: Asked()))
        try #require(KeychainStore.load(forKey: KeychainKey.maerSyncToken) == "token-of-a", "the precondition: the token stayed")
        #expect(MaerSyncAccess.stored() == nil, "the stored access is whole again with the token that stayed")
        #expect(MaerSyncCarriers.session.access == nil, "the session carries with the token that stayed")
    }

    @Test("after a sign-out with a token that stayed, the next sign-in takes its own token")
    func theNextSignInStartsClean() throws {
        let stand = try signedIn()
        defer { stand.restore(base) }
        MaerSyncSignIn.signOut(delete: seam(keeping: KeychainKey.maerSyncToken, asked: Asked()))
        MaerSyncSignIn.store(MaerSyncAccess(baseURL: base, token: "token-of-b"), owner: owner)
        #expect(MaerSyncAccess.stored()?.token == "token-of-b")
        #expect(MaerSyncCarriers.session.access?.token == "token-of-b", "the sign-in did not lift the sign-out")
    }

    @Test("a token that stayed stays out after a restart: the start deletes it again and reads back, no session takes it")
    func aStandingTokenStaysOutAfterARestart() throws {
        let stand = try signedIn()
        defer { stand.restore(base) }
        MaerSyncSignIn.signOut(delete: seam(keeping: KeychainKey.maerSyncToken, asked: Asked()))
        // The restart: a new session over the keychain as it stands.
        let suiteName = "maersync-signout-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let transport = MaerSyncCarrierTests.FakeTransport()
        let restarted = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                        access: { MaerSyncAccess.stored() }, deviceId: { "dev-a" }, defaults: defaults)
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

    @Test("the app's start repeats a marked sign-out", .needsTheSources)
    func theStartRepeatsTheSignOut() throws {
        let sources = try ["Sources/Networking/MaerSyncCarriers.swift", "Sources/ViewModels/AppHousekeeping.swift", "Sources/MaerApp.swift"]
            .compactMap { try? SourceTree.text(SourceTree.root.appendingPathComponent($0)) }
            .joined()
        #expect(sources.contains("MaerSyncSignIn.repeatSignOutAtStart()"), "no start repeats the sign-out")
    }
}
#endif
