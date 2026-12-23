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
@Suite(.serialized, .ownStores)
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

    /// Stored at `address`, a token and the host's feed key in the keychain.
    private func stored(at address: String) throws {
        AppStorageKeys.maerSyncURLValue = address
        try #require(AppStorageKeys.setMaerSyncToken("token-of-a"))
        FeedKeyStore.keep(Data(repeating: 7, count: 32), for: root)
        try #require(FeedKeyStore.held(for: root) != nil, "the precondition: the feed key stands")
    }

    @Test("signing out at an address stored with a path forgets the host's feed key, reads it back as gone and marks the root")
    func signingOutForgetsTheFeedKey() throws {
        try stored(at: stored)
        defer { MaerSyncSignOutReadBackTests.sessionReadsTheAppAgain() }
        let back = MaerSyncSignIn.signOut()
        #expect(FeedKeyStore.held(for: root) == nil, "the feed key stayed")
        #expect(back.feedKey == .gone)
        #expect(MaerSyncSignedOutMark.isSet(root), "no mark at the root")
    }

    @Test("signing out at an address with a path forgets the feed key, also over a service access that stands from before")
    func signingOutOverALeftoverAccess() throws {
        try #require(AppStorageKeys.setMaerSyncAccess(MaerSyncStoredAccess(url: "https://other.example.test", owner: "other", token: "token-of-other")))
        try signingOutForgetsTheFeedKey()
        #expect(AppStorageKeys.maerSyncAccessRead == .missing, "the access from before stayed")
    }

    @Test("the start under that mark deletes a feed key that stayed, and reads it back")
    func theStartDeletesItAgain() throws {
        try stored(at: stored)
        defer { MaerSyncSignOutReadBackTests.sessionReadsTheAppAgain() }
        MaerSyncSignedOutMark.set(root)
        let back = MaerSyncSignIn.repeatSignOutAtStart()
        #expect(back?.feedKey == .gone, "the start left the feed key: \(String(describing: back))")
        #expect(FeedKeyStore.held(for: root) == nil)
    }

    /// Said once per process, whichever case reads such an address first.
    @Test("the read of the access says once per start why an address with a path reads as signed out")
    func theReadSaysWhy() throws {
        try stored(at: stored)
        #expect(MaerSyncAccess.read() == .absent)
        #expect(MaerSyncAccess.read() == .absent)
        let lines = try AppLogLines.library(since: Date().addingTimeInterval(-86_400),
                                            prefix: "MAERSYNC stored address with a path, query or fragment reads as signed out host=")
        #expect(lines.count == 1, "said \(lines.count) times: \(lines)")
    }

    /// The five forms measured: a query or a fragment after the host, no path.
    static let queryForms = ["https://sync.example.test/?x=1", "https://sync.example.test?x=1",
                             "https://sync.example.test/#a", "https://sync.example.test#a",
                             "https://sync.example.test/?x=1#a"]

    @Test("a query or a fragment without a path is refused like a path, reads as signed out, signs out at the root and says the sentence without a path")
    func queryAndFragmentAreRefused() {
        let sentence = String(localized: "Enter the address of the service without a path, such as https://sync.example.com.")
        for raw in Self.queryForms {
            #expect(MaerSyncPaths.normalized(raw) == nil, "\(raw) was taken as a base")
            #expect(MaerSyncPaths.signOutBase(raw) == root, "\(raw) signs out at \(String(describing: MaerSyncPaths.signOutBase(raw)))")
            #expect(MaerSyncPaths.readsSignedOutForPath(raw), "\(raw) does not read as signed out")
            #expect(MaerSyncPaths.badAddressSentence(for: raw) == sentence, "\(raw) says another sentence")
        }
        #expect(MaerSyncPaths.signOutBase("https://sync.example.test:8443/?x=1") == URL(string: "https://sync.example.test:8443"))
    }

    @Test("what stays: the plain base, with a slash, a home address with a port and an IPv6 host are taken; a path and a user stay refused")
    func whatStays() {
        #expect(MaerSyncPaths.normalized("https://sync.example.test") == URL(string: "https://sync.example.test"))
        #expect(MaerSyncPaths.normalized("https://sync.example.test/") == URL(string: "https://sync.example.test"))
        #expect(MaerSyncPaths.normalized("http://192.168.1.2:8080") == URL(string: "http://192.168.1.2:8080"))
        #expect(MaerSyncPaths.normalized("https://[::1]:8443") == URL(string: "https://[::1]:8443"))
        #expect(MaerSyncPaths.normalized("https://sync.example.test/maer") == nil)
        #expect(MaerSyncPaths.normalized("https://a:b@sync.example.test") == nil)
    }

    @Test("an old stored address with a query reads as signed out without a throw, and signing out at it forgets the host's feed key and marks the root")
    func aStoredQueryThrowsNothing() throws {
        try stored(at: "https://sync.example.test/?x=1")
        defer { MaerSyncSignOutReadBackTests.sessionReadsTheAppAgain() }
        #expect(MaerSyncAccess.read() == .absent, "the stored query reads as an access")
        let back = MaerSyncSignIn.signOut()
        #expect(FeedKeyStore.held(for: root) == nil, "the feed key stayed")
        #expect(back.feedKey == .gone)
        #expect(MaerSyncSignedOutMark.isSet(root), "no mark at the root")
    }
}
#endif
