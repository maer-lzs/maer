// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Nothing goes to a public http address without the person's consent: no
/// sign-in, no request in the background. The consent is kept per exact
/// address, a changed address asks anew, signing out forgets it, and a source
/// that was signed in over public http before has the consent.
@Suite(.ownStores)
struct CleartextConsentTests {
    private func defaults() -> UserDefaults {
        let suite = "cleartext-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suite)!
        store.removePersistentDomain(forName: suite)
        return store
    }

    @Test("the consent is kept per exact address: case of the host and a trailing slash are the same address, another port, path or host is not")
    func perExactAddress() {
        let store = defaults()
        let address = "http://music.example.com:4533/sub"
        #expect(!CleartextConsent.isGiven(address, defaults: store))
        CleartextConsent.give(address, defaults: store)
        #expect(CleartextConsent.isGiven(address, defaults: store))
        #expect(CleartextConsent.isGiven("http://Music.Example.com:4533/sub/", defaults: store))
        for other in ["http://music.example.com:4534/sub", "http://music.example.com:4533/other",
                      "http://music.example.org:4533/sub", "http://music.example.com/sub"] {
            #expect(!CleartextConsent.isGiven(other, defaults: store), "\(other) has the consent")
        }
        CleartextConsent.forget(address, defaults: store)
        #expect(!CleartextConsent.isGiven(address, defaults: store), "signing out did not forget")
    }

    @Test("a request may go: encrypted and at home always, public http only with the consent")
    func mayReach() {
        let store = defaults()
        #expect(CleartextConsent.mayReach("https://music.example.com", defaults: store))
        #expect(CleartextConsent.mayReach("http://192.168.1.20:4533", defaults: store))
        #expect(CleartextConsent.mayReach("http://box.tail1234.ts.net", defaults: store))
        #expect(!CleartextConsent.mayReach("http://music.example.com", defaults: store), "a public http address went out without consent")
        CleartextConsent.give("http://music.example.com", defaults: store)
        #expect(CleartextConsent.mayReach("http://music.example.com", defaults: store))
    }

    @Test("the question comes only where the consent is missing, and asks anew for a changed address")
    func theQuestionFollowsTheConsent() {
        let address = "http://consent-\(UUID().uuidString.prefix(8).lowercased()).example.com"
        #expect(CleartextAddress.asksBeforeSignIn(address))
        CleartextConsent.give(address)
        #expect(!CleartextAddress.asksBeforeSignIn(address), "asked again after the consent")
        #expect(CleartextAddress.asksBeforeSignIn(address + ":8080"), "a changed address did not ask")
    }

    @Test("the step of the update: a source set up over public http before has the consent, once")
    func theUpdateCountsAsAgreed() {
        let store = defaults()
        CleartextConsent.seedFromConfigured(["http://old.example.com", "https://safe.example.com", "http://10.0.0.5"],
                                            defaults: store)
        #expect(CleartextConsent.isGiven("http://old.example.com", defaults: store), "a source set up before broke off")
        #expect(!CleartextConsent.isGiven("http://10.0.0.5", defaults: store), "a home address needs no consent and gets none")
        CleartextConsent.seedFromConfigured(["http://later.example.com"], defaults: store)
        #expect(!CleartextConsent.isGiven("http://later.example.com", defaults: store),
                "a source set up after the update got the consent without the question")
    }

    @Test("the step of the update counts the server an older build signed in to, and waits while the keychain does not answer")
    @MainActor
    func theUpdateKnowsTheServerOfTheKeychain() {
        let music = "http://music.example.com", books = "http://books.example.com"
        func counted(_ server: KeychainRead, _ token: KeychainRead) -> [String]? {
            MaerApp.addressesOfTheUpdate(configured: [music], server: server, token: token)
        }
        let address = KeychainRead.value(Secret(books)), token = KeychainRead.value(Secret("t"))
        #expect(counted(address, token) == [music, books], "the signed in server breaks off after the update")
        #expect(counted(address, .missing) == [music], "a server signed out of has the consent without the question")
        #expect(counted(.missing, .missing) == [music])
        #expect(counted(.unreadable, .unreadable) == nil, "the step ran without knowing the server")
        #expect(counted(address, .unreadable) == nil)
    }

    @Test("the step of the update leaves no mark while the keychain is locked, and gives the signed in server its consent once it opens")
    @MainActor
    func theStepWaitsForTheKeychain() throws {
        let own = try #require(OwnStores.current)
        let books = "http://books.example.com"
        KeychainStore.save(books, forKey: KeychainKey.serverURL)
        KeychainStore.save("t", forKey: KeychainKey.apiToken)
        own.keychain.lock()
        MaerApp.seedCleartextConsents()
        #expect(!own.defaults.bool(forKey: AppStorageKeys.cleartextConsentsSeeded), "the step ran without knowing the server")
        own.keychain.lock(false)
        MaerApp.seedCleartextConsents()
        #expect(CleartextConsent.isGiven(books), "the signed in server breaks off after the update")
        #expect(own.defaults.bool(forKey: AppStorageKeys.cleartextConsentsSeeded))
    }

    /// A device of a build whose step ran and left out the server of the
    /// keychain, with that server signed in.
    private func deviceAfterTheFirstStep(signedInTo server: String) throws -> OwnStores {
        let own = try #require(OwnStores.current)
        own.defaults.set(true, forKey: AppStorageKeys.cleartextConsentsSeeded)
        KeychainStore.save(server, forKey: KeychainKey.serverURL)
        KeychainStore.save("t", forKey: KeychainKey.apiToken)
        return own
    }

    @Test("a device whose first step left out the signed in server gives it the consent, once, and to no other source")
    @MainActor
    func theSecondStepKnowsTheSignedInServer() throws {
        let books = "http://books.example.com", music = "http://music.example.com"
        _ = try deviceAfterTheFirstStep(signedInTo: books)
        AppStorageKeys.subsonicServerURLValue = music
        MaerApp.seedCleartextConsents()
        #expect(CleartextConsent.isGiven(books), "the signed in server stays without a connection")
        #expect(!CleartextConsent.isGiven(music), "the second step agreed for another source")
        CleartextConsent.forget(books)
        MaerApp.seedCleartextConsents()
        #expect(!CleartextConsent.isGiven(books), "the second step ran twice")
    }

    @Test("after the second step a changed address is asked, also one that stands signed in at the next start")
    @MainActor
    func theSecondStepLeavesAChangedAddressToTheQuestion() throws {
        let changed = "http://books.example.com:8080"
        _ = try deviceAfterTheFirstStep(signedInTo: "http://books.example.com")
        MaerApp.seedCleartextConsents()
        #expect(CleartextAddress.asksBeforeSignIn(changed), "another port has the consent of the signed in server")
        KeychainStore.save(changed, forKey: KeychainKey.serverURL)
        MaerApp.seedCleartextConsents()
        #expect(CleartextAddress.asksBeforeSignIn(changed), "a changed address got the consent without the question")
    }

    @Test("the second step waits while the keychain does not answer, and leaves no mark")
    @MainActor
    func theSecondStepWaitsForTheKeychain() throws {
        let books = "http://books.example.com"
        let own = try deviceAfterTheFirstStep(signedInTo: books)
        own.keychain.lock()
        MaerApp.seedCleartextConsents()
        #expect(!own.defaults.bool(forKey: AppStorageKeys.cleartextSignedInServerSeeded), "the step ran without knowing the server")
        own.keychain.lock(false)
        MaerApp.seedCleartextConsents()
        #expect(CleartextConsent.isGiven(books), "the signed in server stays without a connection")
    }

    @Test("a device signed in to no server has the second step behind it, so a later sign-in is asked")
    @MainActor
    func theSecondStepCountsWithoutASignIn() throws {
        let own = try #require(OwnStores.current)
        let books = "http://books.example.com"
        own.defaults.set(true, forKey: AppStorageKeys.cleartextConsentsSeeded)
        MaerApp.seedCleartextConsents()
        KeychainStore.save(books, forKey: KeychainKey.serverURL)
        KeychainStore.save("t", forKey: KeychainKey.apiToken)
        MaerApp.seedCleartextConsents()
        #expect(CleartextAddress.asksBeforeSignIn(books), "a sign-in after the update got the consent without the question")
    }

    @Test("without consent the Pinchflat door sends nothing and says why")
    func aDoorRefusesWithoutConsent() async throws {
        let base = try #require(URL(string: "http://pinchflat-\(UUID().uuidString.prefix(8).lowercased()).example.com"))
        await #expect(throws: CleartextRefusal.self) {
            _ = try await PinchflatClient.fetchFeedURLs(base: base, token: "t", login: (user: "u", password: "p"))
        }
    }

    // Every door asks: `CleartextDoorTests.everySendingFunctionAsks` reads it
    // by the form of the code, so a new sending function is found without a
    // list to keep.

    @Test("signing out of gpodder and removing the Pinchflat server forget the consent of their address, not another's")
    @MainActor
    func leavingAServerForgetsItsConsent() throws {
        let pods = "http://pods.example.com", tube = "http://tube.example.com"
        AppStorageKeys.set(pods, for: AppStorageKeys.gpodderServerURL)
        PinchflatClient.setServer(url: try #require(URL(string: tube)), routeToken: nil, user: nil, password: nil)
        for address in [pods, tube] { CleartextConsent.give(address) }
        GPodderSync.shared.disconnect(shelf: nil)
        #expect(!CleartextConsent.isGiven(pods), "signing out of gpodder kept the consent")
        #expect(CleartextConsent.isGiven(tube), "signing out of gpodder took another server's consent")
        PinchflatClient.disconnect()
        #expect(!CleartextConsent.isGiven(tube), "removing the Pinchflat server kept the consent")
    }
}
#endif
