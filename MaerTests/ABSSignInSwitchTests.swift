// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Network
import os
import OSLog
import SwiftUI
import Testing
import UIKit
@testable import Maer

/// A sign-in to an Audiobookshelf server runs on a fresh client: the
/// request to a new address carries no token of the server signed in
/// before, a failed sign-in leaves the shared client as it was, and only a
/// sign-in that worked hands it address and token. Through the real
/// `connect()` against a loopback server that writes down what it was sent.
extension SignOutSuites {
@MainActor
@Suite(.serialized, .ownStores)
struct ABSSignInSwitchTests {
    /// Everything a sign-in writes outside the client, put back after the
    /// witness.
    struct Stand {
        let url = KeychainStore.load(forKey: KeychainKey.serverURL)
        let token = KeychainStore.load(forKey: KeychainKey.apiToken)
        let signedIn = AppStorageKeys.string(AppStorageKeys.absSignedInServer)
        let signedInUser = AppStorageKeys.string(AppStorageKeys.absSignedInUser)
        let switchedAt = UserDefaults.standard.object(forKey: AppStorageKeys.absServerSwitchedAt)
        let moreThanOne = UserDefaults.standard.object(forKey: AppStorageKeys.absMoreThanOneServer)
        let known = UserDefaults.standard.data(forKey: KnownServers.storeKey)
        /// The index of the search a sign-in reaches while the stand holds.
        let search = SpotlightRecorder()
        private let putBackSearch: () -> Void
        init() {
            if #available(iOS 27, *) {
                let kept = SpotlightIndex.index
                SpotlightIndex.index = search.index()
                putBackSearch = { SpotlightIndex.index = kept }
            } else {
                putBackSearch = {}
            }
        }
        func restore() {
            putBackSearch()
            if let url { KeychainStore.save(url.reveal(), forKey: KeychainKey.serverURL) } else { KeychainStore.delete(forKey: KeychainKey.serverURL) }
            if let token { KeychainStore.save(token.reveal(), forKey: KeychainKey.apiToken) } else { KeychainStore.delete(forKey: KeychainKey.apiToken) }
            AppStorageKeys.set(signedIn, for: AppStorageKeys.absSignedInServer)
            AppStorageKeys.set(signedInUser, for: AppStorageKeys.absSignedInUser)
            UserDefaults.standard.set(switchedAt, forKey: AppStorageKeys.absServerSwitchedAt)
            UserDefaults.standard.set(moreThanOne, forKey: AppStorageKeys.absMoreThanOneServer)
            UserDefaults.standard.set(known, forKey: KnownServers.storeKey)
        }
    }

    /// A stand keeps every sign-in of the suite away from the real index of
    /// the search: forgetting a server there waits for the system, over a
    /// minute under load. The index is one for the whole process:
    /// sign-ins of suites running beside this one forget into the same
    /// recorder while the stand holds, so the witness counts its own call,
    /// not the whole list. Two such
    /// sign-ins are asked here, in line before its own.
    @Test("within a stand the search the sign-in forgets is the recorder of the stand")
    @available(iOS 27, *)
    func aStandHoldsTheSearch() async {
        let stand = Stand()
        defer { stand.restore() }
        SpotlightIndex.forgetInLine()
        SpotlightIndex.forgetInLine()
        await SpotlightIndex.settled()
        let before = stand.search.calls.filter { $0 == "remove" }.count
        await SpotlightIndex.forget()
        let after = stand.search.calls.filter { $0 == "remove" }.count
        #expect(after > before, "the sign-in reached another index: \(stand.search.calls)")
    }

    /// The loopback speaks plain HTTP. A TLS greeting is closed at once, so
    /// an ask over https fails in a moment instead of at the limit of the
    /// request (three times twenty seconds with its retries).
    @Test("the loopback closes a TLS greeting instead of leaving it to the limit of the request")
    func theLoopbackClosesATLSGreeting() async throws {
        let server = try await ABSLoopback.start(login: .refuse, libraries: .refuse)
        defer { server.stop() }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let url = try #require(URL(string: server.address.replacingOccurrences(of: "http://", with: "https://") + "/api/me"))
        do {
            _ = try await session.data(from: url)
            Issue.record("the plain server answered over https")
        } catch {
            #expect((error as? URLError)?.code != .timedOut, "the https ask waited for its limit")
        }
    }

    /// Signed in to A: the shared client holds A's address and token.
    private func signedInToA(_ address: String = "https://abs.a.example") -> AuthViewModel {
        AuthViewModel(read: { key in
            switch key {
            case KeychainKey.serverURL: return .value(Secret(address))
            case KeychainKey.apiToken: return .value("token-of-a")
            default: return .missing
            }
        })
    }

    @Test("the sign-in request to a new address carries no bearer of A")
    func theSignInToANewAddressCarriesNoTokenOfA() async throws {
        let stand = Stand()
        defer { stand.restore() }
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        let auth = signedInToA()
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "passwort-fuer-b"
        await auth.connect()
        let seen = server.requests
        // A sign-in that never reached this host asks nothing of it.
        try #require(seen.first?.path == "/login",
                     "the sign-in did not reach this host: \(auth.errorMessage ?? "-") \(server.diagnosis)")
        #expect(seen.map(\.path) == ["/login", "/api/libraries", "/api/me"], "\(seen.map(\.path)) \(server.diagnosis)")
        #expect(seen.first?.authorization == nil, "the sign-in to B carried: \(String(describing: seen.first?.authorization))")
        #expect(!seen.contains { $0.authorization?.contains("token-of-a") == true }, "a request to B carried the token of A")
    }

    /// The server names no user, so its name alone does not tell whose a
    /// waiting bookmark is.
    @Test("a bookmark waiting at a server that names no user does not go out under the next account there", .ownWidgetFiles)
    func aWaitingBookmarkStaysWithItsAccount() async throws {
        let stand = Stand()
        defer { stand.restore() }
        let server = try await ABSLoopback.start(login: .accept("token-new"), libraries: .accept)
        defer { server.stop() }
        AppStorageKeys.set(ABSServerScope.identity(of: server.address), for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInUser)
        let queue = BookmarkQueue(store: AppStorageKeys.store)
        queue.enqueue(.create(itemId: "li_waiting", time: 30, title: "of the account before"))
        // The user was learned later, and another account signs in.
        AppStorageKeys.set("user-a", for: AppStorageKeys.absSignedInUser)
        let auth = signedInToA(server.address)
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "passwort"
        await auth.connect()
        try #require(auth.errorMessage == nil, "\(String(describing: auth.errorMessage)) \(server.diagnosis)")
        try #require(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == nil, "the precondition: the server names no user")

        let provider = BookmarkQueueTests.HookProvider()
        await queue.flush(provider: provider)
        #expect(provider.created.isEmpty, "the bookmark of the account before went out under the next one")
        #expect(queue.effectiveBookmarks(forItemId: "li_waiting").isEmpty, "it is shown to the next account")
        #expect(queue.pendingOps().count == 1, "it is gone")
        queue.enqueue(.create(itemId: "li_waiting", time: 60, title: "of the next account"))
        await queue.flush(provider: provider)
        #expect(provider.created == [60], "the account signed in now does not send its own")
    }

    @Test("a failed sign-in leaves the shared client on A with the token of A, with password and with token")
    func aFailedSignInLeavesTheSharedClient() async throws {
        let stand = Stand()
        defer { stand.restore() }
        let refusing = try await ABSLoopback.start(login: .refuse, libraries: .refuse)
        defer { refusing.stop() }
        for mode in [AuthViewModel.LoginMode.password, .token] {
            let auth = signedInToA()
            auth.serverURLString = refusing.address
            auth.loginMode = mode
            auth.username = "hoerer"
            auth.password = "falsch"
            auth.apiToken = "token-typed-for-b"
            await auth.connect()
            #expect(auth.errorMessage != nil, "\(mode): the precondition: the sign-in failed")
            #expect(auth.apiClient.baseURL.absoluteString == "https://abs.a.example",
                    "\(mode): the shared client points at \(auth.apiClient.baseURL)")
            #expect(auth.apiClient.token == "token-of-a", "\(mode): the shared client holds another token")
        }
    }

    @Test("a successful sign-in gives the shared client the address and the token of B")
    func aSignInThatWorkedHandsOverBoth() async throws {
        let stand = Stand()
        defer { stand.restore() }
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        let auth = signedInToA()
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "passwort-fuer-b"
        await auth.connect()
        #expect(auth.errorMessage == nil, "\(String(describing: auth.errorMessage)) \(server.diagnosis)")
        #expect(auth.apiClient.baseURL.absoluteString == server.address)
        #expect(auth.apiClient.token == "token-of-b")
        #expect(KeychainStore.load(forKey: KeychainKey.apiToken) == "token-of-b")
    }

    @Test("an address the keychain does not take keeps the sign-in before: no token stored, the client and the address stay")
    func anAddressNotStoredKeepsTheSignInBefore() async throws {
        let stand = Stand()
        defer { stand.restore() }
        KeychainStore.save("https://abs.a.example", forKey: KeychainKey.serverURL)
        KeychainStore.save("token-of-a", forKey: KeychainKey.apiToken)
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        let auth = AuthViewModel(read: { key in
            switch key {
            case KeychainKey.serverURL: return .value("https://abs.a.example")
            case KeychainKey.apiToken: return .value("token-of-a")
            default: return .missing
            }
        }, saveAddress: { _ in false })
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "passwort-fuer-b"
        await auth.connect()
        #expect(auth.errorMessage != nil, "a sign-in whose address was not stored went through")
        #expect(KeychainStore.load(forKey: KeychainKey.apiToken) == "token-of-a", "the token of B stands beside the address of A")
        #expect(KeychainStore.load(forKey: KeychainKey.serverURL) == "https://abs.a.example")
        #expect(auth.apiClient.baseURL.absoluteString == "https://abs.a.example")
        #expect(auth.apiClient.token == "token-of-a")
    }

    @Test("a token not taken and an address before that cannot be put back: both go, signed out, the next start reads no mixed pair")
    func noPairLeftMixed() async throws {
        let stand = Stand()
        defer { stand.restore() }
        KeychainStore.save("https://abs.a.example", forKey: KeychainKey.serverURL)
        KeychainStore.save("token-of-a", forKey: KeychainKey.apiToken)
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        var saves = 0
        let auth = AuthViewModel(read: { key in
            switch key {
            case KeychainKey.serverURL: return .value("https://abs.a.example")
            case KeychainKey.apiToken: return .value("token-of-a")
            default: return .missing
            }
        }, saveAddress: { address in
            saves += 1
            // The new address holds, the address before does not go back.
            if saves == 1 { KeychainStore.save(address, forKey: KeychainKey.serverURL); return true }
            return false
        }, storeToken: { _ in .old })
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "passwort-fuer-b"
        await auth.connect()
        #expect(saves == 2, "the address before was not put back: \(saves)")
        #expect(KeychainStore.load(forKey: KeychainKey.serverURL) == nil, "an address stays beside a token it does not belong to")
        #expect(KeychainStore.load(forKey: KeychainKey.apiToken) == nil)
        #expect(!auth.isLoggedIn)
        #expect(auth.errorMessage == String(localized: "Signed out."))
    }

    @Test("a token not taken and the address before put back: the pair before stands in the keychain and the person stays signed in as before")
    func theAddressBeforeGoesBack() async throws {
        let stand = Stand()
        defer { stand.restore() }
        KeychainStore.save("https://abs.a.example", forKey: KeychainKey.serverURL)
        KeychainStore.save("token-of-a", forKey: KeychainKey.apiToken)
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        var saved: [String] = []
        let auth = AuthViewModel(read: { key in
            switch key {
            case KeychainKey.serverURL: return .value("https://abs.a.example")
            case KeychainKey.apiToken: return .value("token-of-a")
            default: return .missing
            }
        }, saveAddress: { address in
            saved.append(address)
            KeychainStore.save(address, forKey: KeychainKey.serverURL)
            return true
        }, storeToken: { _ in .old })
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "passwort-fuer-b"
        await auth.connect()
        #expect(saved.count == 2 && saved.last == "https://abs.a.example", "the address before did not go back: \(saved)")
        #expect(KeychainStore.load(forKey: KeychainKey.serverURL) == "https://abs.a.example")
        #expect(KeychainStore.load(forKey: KeychainKey.apiToken) == "token-of-a")
        #expect(auth.errorMessage == String(localized: "The sign-in could not be stored in the keychain."))
    }

    /// The quiet case: the sign-in succeeds, the keychain takes its token
    /// not and none stood before. The token holds until the app ends; the
    /// card of the session says so, until a sign-in stores the token.
    @Test("a sign-in whose token the keychain does not take succeeds and says so, until a sign-in stores it")
    func aTokenNotKeptIsSaid() async throws {
        let stand = Stand()
        defer { stand.restore() }
        KeychainStore.delete(forKey: KeychainKey.serverURL)
        KeychainStore.delete(forKey: KeychainKey.apiToken)
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        var stores: [TokenStore.Outcome] = [.none, .new]
        let auth = AuthViewModel(read: { _ in .missing }, saveAddress: { address in
            KeychainStore.save(address, forKey: KeychainKey.serverURL)
            return true
        }, storeToken: { _ in stores.isEmpty ? .new : stores.removeFirst() })
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "passwort-fuer-b"
        await auth.connect()
        #expect(auth.isLoggedIn, "the sign-in did not hold")
        #expect(auth.signInNotKept == String(localized: "The sign-in could not be stored in the keychain."),
                "the quiet case says nothing: \(String(describing: auth.signInNotKept))")
        // A sign-in clears the password field; the next one types it again.
        auth.password = "passwort-fuer-b"
        await auth.connect()
        #expect(auth.isLoggedIn, "the second sign-in did not hold")
        #expect(auth.signInNotKept == nil, "a sign-in that stored its token leaves the sentence")
    }

    /// A sign-out ends the sign-in the sentence spoke of, as it resets every
    /// other state of the session.
    @Test("a sign-out ends the sentence of a token not kept")
    func aSignOutEndsTheSentence() async throws {
        let stand = Stand()
        defer { stand.restore() }
        KeychainStore.delete(forKey: KeychainKey.serverURL)
        KeychainStore.delete(forKey: KeychainKey.apiToken)
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        let auth = AuthViewModel(read: { _ in .missing }, saveAddress: { address in
            KeychainStore.save(address, forKey: KeychainKey.serverURL)
            return true
        }, storeToken: { _ in .none })
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "passwort-fuer-b"
        await auth.connect()
        #expect(auth.signInNotKept != nil, "the precondition: the sentence stands")
        auth.logout()
        #expect(auth.signInNotKept == nil, "the sentence outlived the sign-out")
    }

    /// The height the card of the session takes on a page.
    private func cardHeight(_ auth: AuthViewModel) -> CGFloat {
        UIHostingController(rootView: AbsSessionStateBanner(auth: auth))
            .sizeThatFits(in: CGSize(width: 390, height: 800)).height
    }

    @Test("the card of the session shows a token not kept and nothing once a sign-in stores it")
    func theCardShowsATokenNotKept() async throws {
        let stand = Stand()
        defer { stand.restore() }
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        var stores: [TokenStore.Outcome] = [.none, .new]
        let auth = AuthViewModel(storeToken: { _ in stores.removeFirst() })
        let before = cardHeight(auth)
        var heights: [CGFloat] = []
        for _ in 0..<2 {
            auth.serverURLString = server.address
            auth.username = "hoerer"
            auth.password = "passwort-fuer-b"
            await auth.connect()
            try #require(auth.isLoggedIn, "\(auth.errorMessage ?? "-") \(server.diagnosis)")
            heights.append(cardHeight(auth))
        }
        #expect(heights[0] > before, "the card says nothing about a token not kept")
        #expect(heights[1] == before, "the card still speaks after the token was stored")
    }

    @Test("an address before that cannot be read stops the sign-in before the new one is stored: nothing saved, the token not touched, the sentence of a locked device")
    func anUnreadableAddressBeforeStopsTheSignIn() async throws {
        let stand = Stand()
        defer { stand.restore() }
        KeychainStore.save("https://abs.a.example", forKey: KeychainKey.serverURL)
        KeychainStore.save("token-of-a", forKey: KeychainKey.apiToken)
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        var saves = 0
        var tokens = 0
        let auth = AuthViewModel(read: { key in
            switch key {
            case KeychainKey.serverURL: return .unreadable
            case KeychainKey.apiToken: return .value("token-of-a")
            default: return .missing
            }
        }, saveAddress: { _ in
            saves += 1
            return true
        }, storeToken: { _ in
            tokens += 1
            return .new
        })
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "passwort-fuer-b"
        await auth.connect()
        #expect(saves == 0, "the new address was stored over one that could not be read")
        #expect(tokens == 0, "the token was stored")
        #expect(KeychainStore.load(forKey: KeychainKey.serverURL) == "https://abs.a.example")
        #expect(KeychainStore.load(forKey: KeychainKey.apiToken) == "token-of-a")
        #expect(auth.errorMessage == String(localized: "The server access can be read once this device is unlocked."))
    }

    /// A damaged address before (`.undecodable`, which never heals) is no
    /// locked one: the sign-in goes on as without an address before.
    @Test("a damaged address before does not stop the sign-in: the new address and token are stored and it is signed in")
    func aDamagedAddressBeforeGoesOn() async throws {
        let stand = Stand()
        defer { stand.restore() }
        KeychainStore.delete(forKey: KeychainKey.serverURL)
        KeychainStore.save("token-of-a", forKey: KeychainKey.apiToken)
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        var saved: [String] = []
        var tokens = 0
        let auth = AuthViewModel(read: { key in
            switch key {
            case KeychainKey.serverURL: return .undecodable
            case KeychainKey.apiToken: return .value("token-of-a")
            default: return .missing
            }
        }, saveAddress: { address in
            saved.append(address)
            KeychainStore.save(address, forKey: KeychainKey.serverURL)
            return true
        }, storeToken: { token in
            tokens += 1
            KeychainStore.save(token.reveal(), forKey: KeychainKey.apiToken)
            return .new
        })
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "passwort-fuer-b"
        await auth.connect()
        #expect(saved.count == 1 && tokens == 1, "the sign-in stopped at a damaged address: \(saved) \(tokens)")
        #expect(auth.errorMessage == nil, "\(auth.errorMessage ?? "")")
        #expect(KeychainStore.load(forKey: KeychainKey.apiToken) == "token-of-b")
    }

    @Test("a damaged address before and a token not taken: nothing to put back, address and token go, signed out")
    func aDamagedAddressBeforeAndATokenNotTaken() async throws {
        let stand = Stand()
        defer { stand.restore() }
        KeychainStore.save("https://abs.a.example", forKey: KeychainKey.serverURL)
        KeychainStore.save("token-of-a", forKey: KeychainKey.apiToken)
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        var saved: [String] = []
        let auth = AuthViewModel(read: { key in
            switch key {
            case KeychainKey.serverURL: return .undecodable
            case KeychainKey.apiToken: return .value("token-of-a")
            default: return .missing
            }
        }, saveAddress: { address in
            saved.append(address)
            KeychainStore.save(address, forKey: KeychainKey.serverURL)
            return true
        }, storeToken: { _ in .old })
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "passwort-fuer-b"
        await auth.connect()
        #expect(saved.count == 1, "a damaged address was put back or none was stored: \(saved)")
        #expect(KeychainStore.load(forKey: KeychainKey.serverURL) == nil, "an address stays beside a token it does not belong to")
        #expect(KeychainStore.load(forKey: KeychainKey.apiToken) == nil)
        #expect(!auth.isLoggedIn)
        #expect(auth.errorMessage == String(localized: "Signed out."))
    }

    @Test("a delete that does not hold on the way out is read back: the log line says what still stands")
    func aDeleteThatDoesNotHoldIsReadBack() async throws {
        let stand = Stand()
        defer { stand.restore() }
        let lines = try await SignOutSuites.SignOutReadBackTests.readBackOfSignOut(keeping: [KeychainKey.serverURL])
        #expect(lines.contains { $0.contains("address=stands") && $0.contains("token=gone") }, "the line: \(lines)")
    }

    @Test("when neither delete holds, the log line says both stand")
    func bothThatStayAreReadBack() async throws {
        let stand = Stand()
        defer { stand.restore() }
        let lines = try await SignOutSuites.SignOutReadBackTests.readBackOfSignOut(
            keeping: [KeychainKey.serverURL, KeychainKey.apiToken])
        #expect(lines.contains { $0.contains("address=stands") && $0.contains("token=stands") }, "the line: \(lines)")
    }

    @Test("the address is stored before the token, goes back when the token is not taken, and nothing writes it past that step",
          arguments: [true, false])
    func addressBeforeToken(taken: Bool) async throws {
        let stand = Stand()
        defer { stand.restore() }
        let before = "https://abs.a.example"
        KeychainStore.save(before, forKey: KeychainKey.serverURL)
        KeychainStore.save("token-of-a", forKey: KeychainKey.apiToken)
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        var steps: [String] = []
        let auth = AuthViewModel(saveAddress: { steps.append($0); return true },
                                 storeToken: { _ in steps.append("token"); return taken ? .new : .old })
        auth.serverURLString = server.address
        auth.username = "hoerer"
        auth.password = "passwort-fuer-b"
        await auth.connect()
        #expect(steps == [server.address, "token"] + (taken ? [] : [before]), "\(auth.errorMessage ?? "-") \(server.diagnosis)")
        #expect(KeychainStore.load(forKey: KeychainKey.serverURL) == "https://abs.a.example",
                "the address was written a second time, unchecked")
    }

    /// The widget's two files, put back after the witness: they lie in the
    /// app group, outside the stores of a case.
    private struct WidgetFiles {
        private let kept: [(url: URL, data: Data?)]
        init() throws {
            kept = [try #require(WidgetSnapshot.snapshotURL), try #require(ContinueRows.url)]
                .map { (url: $0, data: try? Data(contentsOf: $0)) }
        }
        /// A title of the former server in both, and a played mark queued for it.
        func plant() {
            WidgetSnapshot(itemId: "li_former", title: "Titel", author: nil, fraction: 0.5, remainingText: nil, isPlaying: false).save()
            let former = WidgetSourceRow(source: .audiobooks, itemId: "li_former", title: "Titel", subtitle: nil, fraction: 0.5,
                                         remainingText: nil, isLive: false, kindSymbol: "book", cover: nil, playedAt: 1)
            #expect(ContinueRows(rows: [former], passAtMs: 1).save(), "the precondition, a row of the former server")
            AppStorageKeys.set(["abspod:show:episode": true], for: AppStorageKeys.absPendingPlayedWrites)
        }
        /// What of the former server still stands.
        static var standing: [String] {
            (WidgetSnapshot.load().map { [$0.itemId] } ?? []) + (ContinueRows.load()?.rows.map(\.itemId) ?? [])
                + (AppStorageKeys.dictionary(AppStorageKeys.absPendingPlayedWrites) ?? [:]).keys
        }
        func restore() {
            for (url, data) in kept {
                if let data { try? data.write(to: url) } else { try? FileManager.default.removeItem(at: url) }
            }
        }
    }

    @Test("a sign-out takes the access and the consent, the server's titles in the widget, its books in the search and the marks queued for it")
    func aSignOutForgetsWhatTheServerLeft() async throws {
        let stand = Stand()
        defer { stand.restore() }
        let files = try WidgetFiles()
        defer { files.restore() }
        files.plant()
        try #require(WidgetFiles.standing.count == 3, "the precondition: \(WidgetFiles.standing)")
        let recorder = SpotlightRecorder()
        let address = "http://abs.a.example.com"
        KeychainStore.save("token-of-a", forKey: KeychainKey.apiToken)
        CleartextConsent.give(address)
        let auth = signedInToA(address)
        if #available(iOS 27, *) {
            SpotlightIndex.$taskIndex.withValue(recorder.index()) { auth.logout() }
        } else {
            auth.logout()
        }
        #expect(!auth.isLoggedIn && KeychainStore.read(forKey: KeychainKey.apiToken) == .missing, "the person's sign-out left the access")
        #expect(!CleartextConsent.isGiven(address), "signing out kept the consent of the address")
        await eventually("the titles of the server are gone") { WidgetFiles.standing.isEmpty }
        if #available(iOS 27, *) {
            await eventually("the books left the search") { recorder.calls == ["remove"] }
        }
    }

    @Test("a switch of the server forgets the former one before it says that the sources changed")
    func aSwitchForgetsBeforeTheSourcesChange() async throws {
        let stand = Stand()
        defer { stand.restore() }
        let files = try WidgetFiles()
        defer { files.restore() }
        files.plant()
        KeychainStore.save("https://abs.a.example", forKey: KeychainKey.serverURL)
        KeychainStore.save("token-of-a", forKey: KeychainKey.apiToken)
        let server = try await ABSLoopback.start(login: .accept("token-of-b"), libraries: .accept)
        defer { server.stop() }
        var standing: [[String]] = []
        let auth = AuthViewModel(sourcesChanged: { standing.append(WidgetFiles.standing) })
        auth.serverURLString = server.address
        auth.username = "hoerer"
        auth.password = "passwort-fuer-b"
        await auth.connect()
        #expect(standing == [[]], "a pass for the new server ran over the former one's titles: \(standing) \(server.diagnosis)")
    }

    /// A sign-in to another server forgets the former server's titles in
    /// the widget, its rows and its snapshot, and from iOS 27 its books in
    /// the device's search, as a sign out does; a sign-in again to the same
    /// server keeps them. The widget's files and the index are put back
    /// after the witness. The sign-in forgets into a recorder bound to its
    /// own task: the stand's recorder is the process's, and sign-ins of
    /// other suites reach it too, so it cannot witness "no removal".
    @Test("a sign-in to another server forgets the titles of the widget and the books of the search, a repeated one to the same server does not")
    func aSignInToAnotherServerForgetsTheWidgetsTitles() async throws {
        let stand = Stand()
        defer { stand.restore() }
        let recorder = SpotlightRecorder()
        let snapshotURL = try #require(WidgetSnapshot.snapshotURL)
        let rowsURL = try #require(ContinueRows.url)
        let keptSnapshot = try? Data(contentsOf: snapshotURL)
        let keptRows = try? Data(contentsOf: rowsURL)
        defer {
            for (url, data) in [(snapshotURL, keptSnapshot), (rowsURL, keptRows)] {
                if let data { try? data.write(to: url) } else { try? FileManager.default.removeItem(at: url) }
            }
        }
        let server = try await ABSLoopback.start(login: .accept("token-new"), libraries: .accept, userId: "user-b")
        defer { server.stop() }
        let sameServer = server.address.replacingOccurrences(of: "http://", with: "https://")
        // Another server; the same server again; the same server with
        // another user, which is another account.
        for (stored, storedUser, forgets) in [("https://abs.a.example", nil, true), (sameServer, nil, false),
                                              (sameServer, "user-a", true)] as [(String, String?, Bool)] {
            AppStorageKeys.set(storedUser, for: AppStorageKeys.absSignedInUser)
            WidgetSnapshot(itemId: "li_former", title: "Titel", author: nil, fraction: 0.5, remainingText: nil, isPlaying: false).save()
            let former = WidgetSourceRow(source: .audiobooks, itemId: "li_former", title: "Titel", subtitle: nil, fraction: 0.5,
                                         remainingText: nil, isLive: false, kindSymbol: "book", cover: nil, playedAt: 1)
            #expect(ContinueRows(rows: [former], passAtMs: 1).save(), "\(stored): the precondition, a row of the former server")
            // A removal asked before, still in the index's line, lands before the count starts.
            if #available(iOS 27, *) { await SpotlightIndex.settled() }
            recorder.calls = []
            let auth = signedInToA(stored)
            auth.serverURLString = server.address
            auth.loginMode = .password
            auth.username = "hoerer"
            auth.password = "passwort"
            let account = MusicAccountSwitch.stored(for: "li_former")
            // A sign-in of a suite running beside this one, outside this
            // case's task: it forgets into the process's index meanwhile.
            if #available(iOS 27, *) { await Task.detached { @MainActor in SpotlightIndex.forgetInLine() }.value }
            if #available(iOS 27, *) {
                await SpotlightIndex.$taskIndex.withValue(recorder.index()) { await auth.connect() }
            } else {
                await auth.connect()
            }
            #expect(auth.errorMessage == nil, "\(stored): \(String(describing: auth.errorMessage)) \(server.diagnosis)")
            #expect((WidgetSnapshot.load() == nil) == forgets, "\(stored): the title of the former server")
            #expect(MusicAccountSwitch.isLeft(account, now: MusicAccountSwitch.stored(for: "li_former")) == forgets,
                    "\(stored): what waits of a title does not learn whose account holds")
            #expect(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == "user-b", "the signed-in user is not noted")
            let rows = ContinueRows.load()?.rows.map(\.itemId)
            #expect(rows == (forgets ? [] : ["li_former"]), "\(stored): the widget's rows \(String(describing: rows))")
            if #available(iOS 27, *) {
                // The removal runs in the index's line, not waited for by the switch.
                await SpotlightIndex.settled()
                #expect(recorder.calls == (forgets ? ["remove"] : []), "\(stored): the books in the search \(recorder.calls)")
            }
        }
    }

    /// One place forgets what a server leaves on the device; the sign out
    /// and the switch both call it, the switch before the sources change.
    @Test("the old server is forgotten in one place, by the sign-out and by the switch, at the switch before the sources are kicked off", .needsTheSources)
    func theFormerServerIsForgottenInOnePlace() throws {
        let auth = try FetchAnswerTests.squeezedSource("Sources/ViewModels/AuthViewModel.swift")
        let place = try #require(ABSPodcastRefreshTests.body(of: "static func forgetFormerServer(", in: auth),
                                 "the one place is gone")
        for step in ["await ServerLeaving.forget(ItemNamespace.isAudiobookshelf, covers: .audiobookshelf, allRows: true, replaced: replaced, player: player)",
                     "if #available(iOS 27, *) { SpotlightIndex.forgetInLine() }",
                     "ABSPodcastProvider.shared.forgetServerSets(keepsMarks: keepsMarks)",
                     "let library = AppSession.shared.libraryViewModel", "await library.forgetServer()"] {
            #expect(place.contains(step), "the one place does not let the server leave the device: \(step)")
        }
        let beforeTheWait = place.components(separatedBy: "await ").first ?? ""
        #expect(beforeTheWait.contains("library.forgetHeldUnfinished()"), "a list of the former server may land while the leaving waits")
        let firstStep = try #require(ABSPodcastRefreshTests.body(
            of: "func forgetHeldUnfinished(", in: FetchAnswerTests.squeezedSource("Sources/ViewModels/LibraryViewModel.swift")))
        #expect(firstStep.contains("serverTurn += 1"), "the first step of the leaving does not end the books' turn")
        for forget in ["ServerLeaving.forget(", "SpotlightIndex.forgetInLine("] {
            #expect(auth.components(separatedBy: forget).count == 2, "\(forget) is called past the one place")
        }
        #expect(auth.contains("sourcesChanged() Task { await Self.forgetFormerServer(keepsMarks: keepsMarks) } }"),
                "the sign out does not forget the former server")
        #expect(auth.contains("func leaveFormerAccount(keepsMarks: Bool = false) async { await Self.forgetFormerServer(keepsMarks: keepsMarks, replaced: true) }"))
        #expect(auth.contains("if another { await leaveFormerAccount(keepsMarks: !switched || goesOn) } if switched, !serverSwitched { await queue.forgetPending(onServer: formerAddress) queue.release(server: formerAddress) } if verdict != .same, leftAddress == nil { await forgetWhatTheServerNamed() } if !serverSwitched || goesOn { await queue.normalizeServers() } sourcesChanged() } catch {"),
                "the switch does not forget the former server before the sources change")
        #expect(auth.contains("Task { [weak self] in await self?.forgetWhatTheServerNamed() await self?.leaveFormerAccount(keepsMarks: true)"),
                "a sign-in put back keeps what the server named for the next person")
    }

    @Test("the same address, only another scheme: the sign-in adopts only after success, as with every address")
    func theSameServerSignsInTheSameWay() async throws {
        let stand = Stand()
        defer { stand.restore() }
        let server = try await ABSLoopback.start(login: .accept("token-new"), libraries: .accept)
        defer { server.stop() }
        // Stored with https, typed with http: the same server by the one rule.
        let stored = server.address.replacingOccurrences(of: "http://", with: "https://")
        #expect(!ServerAddressSwitch.isSwitch(from: stored, to: server.address), "the precondition: one server")
        let auth = signedInToA(stored)
        auth.serverURLString = server.address
        auth.loginMode = .password
        auth.username = "hoerer"
        auth.password = "passwort"
        await auth.connect()
        #expect(auth.errorMessage == nil, "\(String(describing: auth.errorMessage))")
        #expect(server.requests.first?.authorization == nil, "the sign-in carried the stored token")
        #expect(auth.apiClient.baseURL.absoluteString == server.address && auth.apiClient.token == "token-new")
    }
}
}

/// A plain HTTP/1.1 Audiobookshelf stand-in on the loopback: `/login` and
/// `/api/libraries`, one request per connection, each written down with
/// its path and its Authorization header. Unchecked because one lock
/// guards the recorded requests.
nonisolated final class ABSLoopback: @unchecked Sendable {
    /// The answer to `POST /login`. As the server does (`server/Auth.js`),
    /// an accepted sign-in sets the cookie `refresh_token` unless the
    /// request carries `x-return-tokens: true`.
    enum Answer: Sendable {
        case accept(String)
        /// A server that sets the cookie whatever the request asks.
        case acceptSettingTheCookie(String)
        /// A server that restarts: the first sign-in gets 503, the next one
        /// is accepted.
        case acceptAfterUnavailable(String)
        /// A server that gives no long-lived `token`: only an access that
        /// expires and its renewal token.
        case acceptExpiring(access: String, renewal: String)
        case refuse
    }
    enum Listing: Sendable {
        case accept
        case refuse
    }
    /// The single sign-on as the server runs it, rebuilt from its source
    /// (Audiobookshelf 2.37.2, `server/Auth.js`): the start sets the flow's
    /// cookie and redirects to the provider with the app's state, the
    /// exchange without that cookie is `400 No session`.
    enum SingleSignOn: Sendable {
        /// The exchange answers with the long-lived token.
        case token(String)
        /// The exchange answers with an access that expires and no renewal
        /// token.
        case accessOnly
    }
    struct Seen: Sendable {
        let path: String
        let authorization: String?
        var cookie: String? = nil
        var returnTokens: String? = nil
    }

    private let listener: NWListener
    private let taken = OpenConnections()
    private let lock = NSLock()
    private var seen: [Seen] = []
    private var events: [String] = []
    private var loginsAnswered = 0
    private let login: Answer
    private let libraries: Listing
    /// The user id `api/me` answers with; nil answers without one.
    private let userId: String?
    private let singleSignOn: SingleSignOn?
    private(set) var port: UInt16 = 0

    var requests: [Seen] { lock.withLock { seen } }
    var diagnosis: String { lock.withLock { "requests=\(seen.count) events=\(events)" } }
    var address: String { "http://127.0.0.1:\(port)" }

    private init(login: Answer, libraries: Listing, userId: String?, singleSignOn: SingleSignOn?) throws {
        self.login = login
        self.libraries = libraries
        self.userId = userId
        self.singleSignOn = singleSignOn
        listener = try LoopbackListener.make()
    }

    static func start(login: Answer, libraries: Listing, userId: String? = nil,
                      singleSignOn: SingleSignOn? = nil) async throws -> ABSLoopback {
        let server = try ABSLoopback(login: login, libraries: libraries, userId: userId, singleSignOn: singleSignOn)
        server.listener.newConnectionHandler = { [server] connection in
            server.taken.hold(connection)
            connection.start(queue: .global())
            server.receiveHead(connection, buffer: Data())
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let once = OSAllocatedUnfairLock(initialState: false)
            server.listener.stateUpdateHandler = { state in
                let first = once.withLock { done in
                    let was = done
                    if case .ready = state { done = true } else if case .failed = state { done = true }
                    return !was && done
                }
                if first, case .ready = state { continuation.resume(returning: server.listener.port?.rawValue ?? 0) }
                if first, case .failed(let error) = state { continuation.resume(throwing: error) }
            }
            server.listener.start(queue: .global())
        }
        server.port = port
        return server
    }

    func stop() {
        listener.cancel()
        taken.end()
    }

    private func receiveHead(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [self] data, _, done, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            // A TLS greeting (its first byte is a handshake record, 0x16):
            // this server speaks plain HTTP, so it closes at once instead of
            // waiting for a head that never comes.
            if buffer.first == 0x16 {
                lock.withLock { events.append("closed a TLS greeting") }
                connection.cancel()
                return
            }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                answer(connection, head: String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
            } else if !done, error == nil {
                receiveHead(connection, buffer: buffer)
            } else {
                lock.withLock { events.append("closed before a full head") }
                connection.cancel()
            }
        }
    }

    private func answer(_ connection: NWConnection, head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let path = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        let authorization = lines.dropFirst().first { $0.lowercased().hasPrefix("authorization:") }
            .map { String($0.dropFirst("authorization:".count)).trimmingCharacters(in: .whitespaces) }
        let cookie = lines.dropFirst().first { $0.lowercased().hasPrefix("cookie:") }
            .map { String($0.dropFirst("cookie:".count)).trimmingCharacters(in: .whitespaces) }
        let returnTokens = lines.dropFirst().first { $0.lowercased().hasPrefix("x-return-tokens:") }
            .map { String($0.dropFirst("x-return-tokens:".count)).trimmingCharacters(in: .whitespaces) }
        let bare = URLComponents(string: path)?.path ?? path
        lock.withLock {
            seen.append(Seen(path: bare, authorization: authorization, cookie: cookie, returnTokens: returnTokens))
        }
        if let singleSignOn, bare.hasPrefix("/auth/openid") {
            let query = URLComponents(string: path)?.queryItems ?? []
            answerSingleSignOn(connection, path: bare, query: query, cookie: cookie, singleSignOn)
            return
        }
        let renewalCookie = "Set-Cookie: refresh_token=renewal-\(UUID().uuidString); Max-Age=2592000; Path=/; HttpOnly"
        switch (bare, login) {
        case ("/login", .accept(let token)):
            let asked = returnTokens == "true"
            let json = #"{"user":{"token":""# + token + #"","refreshToken":"# + (asked ? #""renewal""# : "null") + "}}"
            send(connection, status: "200 OK",
                 headers: ["Content-Type: application/json"] + (asked ? [] : [renewalCookie]), body: json)
            return
        case ("/login", .acceptSettingTheCookie(let token)):
            send(connection, status: "200 OK", headers: ["Content-Type: application/json", renewalCookie],
                 body: #"{"user":{"token":""# + token + #""}}"#)
            return
        case ("/login", .acceptExpiring(let access, let renewal)):
            send(connection, status: "200 OK", headers: ["Content-Type: application/json"],
                 body: #"{"user":{"id":"u","accessToken":""# + access + #"","refreshToken":""# + renewal + #""}}"#)
            return
        case ("/login", .acceptAfterUnavailable(let token)):
            let first = lock.withLock { () -> Bool in
                loginsAnswered += 1
                return loginsAnswered == 1
            }
            if first {
                send(connection, status: "503 Service Unavailable", headers: [], body: "")
            } else {
                send(connection, status: "200 OK", headers: ["Content-Type: application/json"],
                     body: #"{"user":{"token":""# + token + #""}}"#)
            }
            return
        default:
            break
        }
        let status: String, json: String
        switch (bare, login, libraries) {
        case ("/login", .refuse, _):
            status = "401 Unauthorized"; json = "{}"
        case ("/api/libraries", _, .accept):
            status = "200 OK"; json = #"{"libraries":[]}"#
        case ("/api/me", _, _):
            status = "200 OK"; json = userId.map { #"{"id":""# + $0 + #""}"# } ?? "{}"
        default:
            status = "401 Unauthorized"; json = "{}"
        }
        send(connection, status: status, headers: ["Content-Type: application/json"], body: json)
    }

    /// The two routes of the single sign-on: `/auth/openid` and
    /// `/auth/openid/callback`.
    private func answerSingleSignOn(_ connection: NWConnection, path: String, query: [URLQueryItem],
                                    cookie: String?, _ singleSignOn: SingleSignOn) {
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        switch path {
        case "/auth/openid":
            guard value("redirect_uri") == "maer://oauth" else {
                send(connection, status: "400 Bad Request", headers: [], body: "Invalid redirect_uri")
                return
            }
            let state = value("state") ?? ""
            send(connection, status: "302 Found", headers: [
                "Location: https://id.example/authorize?response_type=code&state=\(state)",
                "Set-Cookie: connect.sid=flow-\(UUID().uuidString); Path=/; HttpOnly",
                "Set-Cookie: auth_method=openid-mobile; Max-Age=315360000; Path=/; HttpOnly",
                "Set-Cookie: auth_state=\(state); Max-Age=600; Path=/; HttpOnly",
                "Set-Cookie: auth_cb=maer%3A%2F%2Foauth; Max-Age=600; Path=/; HttpOnly",
            ], body: "")
        case "/auth/openid/callback":
            guard cookie?.contains("connect.sid=flow-") == true else {
                send(connection, status: "400 Bad Request", headers: [], body: "No session")
                return
            }
            let json = switch singleSignOn {
            case .token(let token): #"{"user":{"id":"u","token":""# + token + #"","accessToken":"short","refreshToken":"long"}}"#
            case .accessOnly: #"{"user":{"id":"u","accessToken":"short"}}"#
            }
            send(connection, status: "200 OK", headers: [
                "Content-Type: application/json",
                "Set-Cookie: openid_id_token=id-\(UUID().uuidString); Max-Age=3600; Path=/; HttpOnly",
            ], body: json)
        default:
            send(connection, status: "404 Not Found", headers: [], body: "")
        }
    }

    private func send(_ connection: NWConnection, status: String, headers: [String], body text: String) {
        let body = Data(text.utf8)
        let head = (["HTTP/1.1 \(status)"] + headers + ["Content-Length: \(body.count)", "Connection: close"])
            .joined(separator: "\r\n") + "\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }
}
#endif
