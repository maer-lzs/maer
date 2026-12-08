// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// An address of the sync service stored with a path, before the path was
/// refused, reads as signed out. Signing out there still forgets the feed
/// key of its host and marks the root, and the log says why the service is
/// gone.
@MainActor
@Suite(.serialized)
struct MaerSyncSignOutPathTests {
    let root = URL(string: "https://sync.example.test")!
    let stored = "https://sync.example.test/maer"

    @Test("the sign-out's address: the base, or the root of an address with a path; nothing without a host")
    func theSignOutBase() {
        #expect(MaerSyncPaths.signOutBase("https://sync.example.test/maer") == URL(string: "https://sync.example.test"))
        #expect(MaerSyncPaths.signOutBase("https://sync.example.test:8443/maer/sync/") == URL(string: "https://sync.example.test:8443"))
        #expect(MaerSyncPaths.signOutBase("https://sync.example.test") == MaerSyncPaths.normalized("https://sync.example.test"))
        #expect(MaerSyncPaths.signOutBase("") == nil)
        #expect(MaerSyncPaths.signOutBase("ftp://sync.example.test/maer") == nil)
    }

    @Test("an address reads as signed out for its path alone: with a path yes, without no, empty no")
    func theSilentSignOut() {
        #expect(MaerSyncPaths.readsSignedOutForPath("https://sync.example.test/maer"))
        #expect(!MaerSyncPaths.readsSignedOutForPath("https://sync.example.test"))
        #expect(!MaerSyncPaths.readsSignedOutForPath(""))
    }

    /// The host's own access, put back afterwards, with the marks of the
    /// root lifted and the feed key of the case gone.
    final class Stand {
        let url = AppStorageKeys.maerSyncURLValue
        let owner = AppStorageKeys.maerSyncOwnerValue
        let token = AppStorageKeys.maerSyncTokenRead.secret?.reveal() ?? ""
        func restore(_ root: URL) {
            if let account = FeedKeyStore.account(for: root) { KeychainStore.delete(forKey: account) }
            MaerSyncSignedOutMark.lift(root)
            AppStorageKeys.maerSyncURLValue = url
            AppStorageKeys.maerSyncOwnerValue = owner
            AppStorageKeys.setMaerSyncToken(token)
            MaerSyncCarriers.session.reloadAccess()
        }
    }

    /// Stored with a path, a token and the host's feed key in the keychain.
    private func storedWithPath() throws -> Stand {
        let stand = Stand()
        try #require(MaerSyncAccess.stored() == nil, "the test host carries a service access")
        AppStorageKeys.maerSyncURLValue = stored
        AppStorageKeys.setMaerSyncToken("token-of-a")
        FeedKeyStore.keep(Data(repeating: 7, count: 32), for: root)
        try #require(FeedKeyStore.held(for: root) != nil, "the precondition: the feed key stands")
        return stand
    }

    @Test("signing out at an address stored with a path forgets the host's feed key, reads it back as gone and marks the root")
    func signingOutForgetsTheFeedKey() throws {
        let stand = try storedWithPath()
        defer { stand.restore(root) }
        let back = MaerSyncSignIn.signOut()
        #expect(FeedKeyStore.held(for: root) == nil, "the feed key stayed")
        #expect(back.feedKey == .gone)
        #expect(MaerSyncSignedOutMark.isSet(root), "no mark at the root")
    }

    @Test("the start under that mark deletes a feed key that stayed, and reads it back")
    func theStartDeletesItAgain() throws {
        let stand = try storedWithPath()
        defer { stand.restore(root) }
        MaerSyncSignedOutMark.set(root)
        let back = MaerSyncSignIn.repeatSignOutAtStart()
        #expect(back?.feedKey == .gone, "the start left the feed key: \(String(describing: back))")
        #expect(FeedKeyStore.held(for: root) == nil)
    }

    @Test("the read of the access says once per start why an address with a path reads as signed out", .needsTheSources)
    func theReadSaysWhy() throws {
        let text = try FetchAnswerTests.squeezedSource("Sources/Networking/MaerSyncClient.swift")
        #expect(text.contains("if MaerSyncPaths.readsSignedOutForPath(url) { MaerSyncPathSilence.sayOnce(url) }"),
                "an address with a path goes silently")
        #expect(text.contains("MAERSYNC stored address with a path reads as signed out host="))
    }
}
#endif
