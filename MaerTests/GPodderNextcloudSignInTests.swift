// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import OSLog
import Testing
@testable import Maer

/// The sign-in at a Nextcloud in the browser and the sign-out: the access is
/// handed out once, goes to the keychain first and to this server alone, and
/// goes back when the person signs out.
@MainActor
@Suite(.ownStores)
struct GPodderNextcloudSignInTests {
    /// What the page of the server was opened with.
    private final class Browser { var pages: [URL] = [] }

    /// The way as the page of the app goes it.
    private func signIn(at host: NextcloudHost, _ browser: Browser = Browser(), wait: () async throws -> Void = {}) async -> NextcloudSignIn.Outcome {
        await NextcloudSignIn.run(at: host.server.url(host.folder), open: { browser.pages.append($0) }, keep: Self.keep, wait: wait)
    }

    private static func keep(_ address: String, _ user: String, _ word: String) -> Bool {
        !GPodderSettingsView.keep(serverURL: address, username: user, password: word, passwordTyped: true).refused
    }

    private func nothingIsKept() -> Bool {
        NextcloudAccess.stored == nil && AppStorageKeys.gpodderStoredPassword == nil && AppStorageKeys.gpodderServerURLValue.isEmpty
    }

    // MARK: - The way in

    @Test("the page of the server is opened once, the access arrives after the person allowed it and signs in, also in a folder", arguments: ["", "/nextcloud"])
    func signedInInTheBrowser(folder: String) async throws {
        let host = try await NextcloudHost.start(folder: folder)
        defer { host.stop() }
        let browser = Browser()
        #expect(await signIn(at: host, browser) == .signedIn)
        #expect(browser.pages.map(\.path) == ["\(folder)/login/v2/flow/page-1"])
        #expect(host.asked == ["GET /status.php", "POST /index.php/login/v2"] + Array(repeating: "POST /login/v2/poll", count: 3))
        #expect(host.server.requests.allSatisfy { $0.header("Authorization") == nil && $0.header("Cookie") == nil && !$0.target.contains("word") })
        #expect(AppStorageKeys.gpodderUsernameValue == "anna" && AppStorageKeys.gpodderStoredPassword == "app-1")
        #expect(ServerAddressSwitch.address(of: AppStorageKeys.gpodderServerURLValue)?.path == folder)
        #expect(NextcloudAccess.stored?.password == "app-1")
        let kept = try #require(GPodderSync.baseURL(from: AppStorageKeys.gpodderServerURLValue))
        try await GPodderClient(config: GPodderConfig(baseURL: kept, username: "anna", password: "app-1", deviceId: "d")).login()
        #expect(!host.asked.contains { $0.contains("/api/2/") }, "a server already known was looked for again")
    }

    @Test("the person reads the name of the app there, and nothing of the device")
    func theNameThePersonReads() async throws {
        let host = try await NextcloudHost.start(.init(looksBefore: 0))
        defer { host.stop() }
        _ = await signIn(at: host)
        let start = try #require(host.server.requests.first { $0.path.hasSuffix("/login/v2") })
        #expect(start.values("User-Agent") == ["Mär"])
    }

    @Test("the access lies in the keychain before the account is stored")
    func theKeychainComesFirst() async throws {
        let host = try await NextcloudHost.start(.init(looksBefore: 0))
        defer { host.stop() }
        var found: Secret?
        let outcome = await NextcloudSignIn.run(at: host.server.url(), open: { _ in }, keep: { address, user, word in
            found = NextcloudAccess.stored?.password
            return Self.keep(address, user, word)
        }, wait: {})
        #expect(outcome == .signedIn && found == "app-1")
    }

    @Test("a server that is no Nextcloud says that it has no such sign-in, and gets no other request")
    func aGpodderServerHasNone() async throws {
        let server = try await OwnPodcastStore.gpodder()
        defer { server.stop() }
        server.reply { _ in .answer(.status(404)) }
        let outcome = await NextcloudSignIn.run(at: server.url(), open: { _ in Issue.record("a page was opened") }, keep: Self.keep, wait: {})
        #expect(outcome == .failed(String(localized: "This server does not work with the browser. Enter your username and password above.")))
        #expect(server.requests.map(\.path) == ["/status.php"])
        #expect(nothingIsKept())
    }

    // MARK: - Only this server

    @Test("an address on another host, or without encryption where the typed one has it, does not count", arguments: [
        ("https://cloud.example/x", "https://cloud.example", true), ("https://CLOUD.example/x", "https://cloud.example/sub", true),
        ("https://cloud.example/x", "http://cloud.example", true), ("http://cloud.example/x", "http://cloud.example", true),
        ("http://cloud.example/x", "https://cloud.example", false), ("https://evil.example/x", "https://cloud.example", false),
        ("https://cloud.example.evil.example", "https://cloud.example", false), ("https://cloud.example@evil.example", "https://cloud.example", false),
        ("https://anna@cloud.example", "https://cloud.example", false), ("ftp://cloud.example", "http://cloud.example", false), ("/login", "https://cloud.example", false),
    ])
    func whichAddressCounts(named: String, typed: String, counts: Bool) throws {
        #expect(NextcloudLogin.belongs(try #require(URL(string: named)), to: try #require(URL(string: typed))) == counts)
    }

    @Test("the server may put the folder right, never the host and never away from https", arguments: [
        ("https://cloud.example/nextcloud/", "https://cloud.example/nextcloud"), ("https://evil.example/nextcloud", "https://cloud.example/index"),
        ("http://cloud.example/nextcloud", "https://cloud.example/index"), ("", "https://cloud.example/index"),
    ])
    func theAddressThatIsKept(named: String, kept: String) throws {
        #expect(NextcloudLogin.address(named: named, typed: try #require(URL(string: "https://cloud.example/index/"))) == kept)
    }

    @Test("a page or a place to ask on another host ends the sign-in before anything is opened or asked", arguments: ["login", "endpoint"])
    func elsewhere(part: String) async throws {
        let host = try await NextcloudHost.start(.init(names: [part: "http://other.example/login/v2/poll"]))
        defer { host.stop() }
        let browser = Browser()
        #expect(await signIn(at: host, browser) == .failed(String(localized: "Your Nextcloud sent Mär to another address, so Mär stopped. In Nextcloud, under Security, create an app password. Enter it above with your username.")))
        #expect(browser.pages.isEmpty && host.asked.count == 2)
        #expect(nothingIsKept())
    }

    @Test("a server that sends every question on to another host names that host, and nothing is opened")
    func theServerMoved() async throws {
        let host = try await NextcloudHost.start(), port = host.server.port
        defer { host.stop() }
        host.change { $0.sendsOn = ("/", "http://localhost:\(port)") }
        let browser = Browser()
        #expect(await signIn(at: host, browser) == .failed(ForeignRedirect.moved(to: "localhost:\(port)").sentence))
        #expect(browser.pages.isEmpty && nothingIsKept())
        #expect(!host.server.requests.contains { $0.header("Host")?.hasPrefix("localhost") == true }, "the other host was asked")
    }

    @Test("a server that names another host for the account keeps the typed address")
    func anotherHostForTheAccount() async throws {
        let host = try await NextcloudHost.start(.init(looksBefore: 0, names: ["server": "http://other.example"]))
        defer { host.stop() }
        #expect(await signIn(at: host) == .signedIn)
        #expect(ServerAddressSwitch.address(of: AppStorageKeys.gpodderServerURLValue)?.host() == host.server.url().host())
    }

    // MARK: - No access, or none that is kept

    @Test("a cancel while waiting says nothing and keeps nothing")
    func cancelledWhileWaiting() async throws {
        let host = try await NextcloudHost.start()
        defer { host.stop() }
        #expect(await signIn(at: host, wait: { throw CancellationError() }) == .cancelled)
        #expect(nothingIsKept() && host.now.made == 0)
        #expect(host.asked.contains("POST /login/v2/poll"), "the precondition: it was waiting")
    }

    @Test("an access that arrives while the person cancels goes back to the server")
    func cancelledAsItArrives() async throws {
        let host = try await NextcloudHost.start(.init(looksBefore: 1))
        defer { host.stop() }
        let way = Task { await signIn(at: host, wait: { withUnsafeCurrentTask { $0?.cancel() } }) }
        #expect(await way.value == .cancelled)
        #expect(host.now.made == 1, "the precondition: the access was handed out")
        #expect(host.now.issued.isEmpty, "an access nobody knows of stays at the server")
        #expect(nothingIsKept())
    }

    @Test("nobody allows it: after the time the server grants it ends with a sentence")
    func nobodyAllowsIt() async throws {
        let host = try await NextcloudHost.start(.init(looksBefore: 1000))
        defer { host.stop() }
        var moment = Date(timeIntervalSince1970: 0)
        let outcome = await NextcloudSignIn.run(at: host.server.url(), open: { _ in }, keep: Self.keep, now: { moment },
                                                wait: { moment += NextcloudLogin.limit / 2 })
        #expect(outcome == .failed(String(localized: "Signing in took too long. Please start again.")))
        #expect(host.now.looksBefore == 997)
    }

    @Test("an access the keychain does not take goes back to the server, with the sentence")
    func theKeychainRefuses() async throws {
        let host = try await NextcloudHost.start(.init(looksBefore: 0))
        defer { host.stop() }
        let keychain = try #require(OwnStores.current).keychain
        keychain.refuseWrites()
        let outcome = await signIn(at: host)
        keychain.refuseWrites(errSecSuccess)
        #expect(outcome == .failed(ErrorSentence.notStored(status: errSecInteractionNotAllowed)))
        #expect(host.now.made == 1 && host.now.issued.isEmpty)
        #expect(nothingIsKept())
    }

    @Test("an account that is not stored leaves the fetched access of the one before")
    func theAccountIsNotStored() async throws {
        let host = try await NextcloudHost.start(.init(looksBefore: 0))
        defer { host.stop() }
        #expect(await signIn(at: host) == .signedIn)
        let outcome = await NextcloudSignIn.run(at: host.server.url(), open: { _ in }, keep: { _, _, _ in false }, wait: {})
        #expect(outcome != .signedIn && host.now.made == 2)
        #expect(host.now.issued == ["app-1"] && NextcloudAccess.stored?.password == "app-1")
    }

    @Test("neither the word of the sign-in nor the access stands in the log")
    func theLogNamesNoAccess() async throws {
        let host = try await NextcloudHost.start()
        defer { host.stop() }
        let since = Date()
        #expect(await signIn(at: host) == .signedIn)
        #expect(await NextcloudSignIn.signedOut(with: NextcloudAccess.stored) == nil)
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let ours = NSPredicate(format: "subsystem == %@", AppLogSubsystem.value)
        let lines = try store.getEntries(at: store.position(date: since), matching: ours).map(\.composedMessage)
        #expect(lines.contains { $0.contains("app password given back") }, "the precondition: the lines stand")
        for word in ["app-1", NextcloudHost.word, "look%2Bword", "page-1", Data("anna:app-1".utf8).base64EncodedString()] {
            #expect(!lines.contains { $0.contains(word) })
        }
    }

    // MARK: - The way out

    @Test("a sign-out gives the fetched access back, and the server takes it no more")
    func theSignOutGivesItBack() async throws {
        let host = try await NextcloudHost.start(folder: "/nextcloud", .init(looksBefore: 0))
        defer { host.stop() }
        #expect(await signIn(at: host) == .signedIn)
        let access = NextcloudAccess.stored
        #expect(GPodderSync().disconnect(shelf: nil))
        #expect(nothingIsKept(), "the access outlives the sign-out on this device")
        #expect(await NextcloudSignIn.signedOut(with: access) == nil)
        #expect(host.now.issued.isEmpty && host.asked.last == "DELETE /ocs/v2.php/core/apppassword")
    }

    @Test("without an answer of the server the device is signed out all the same, and a sentence says where the access still stands")
    func theSignOutWithoutANetwork() async throws {
        let host = try await NextcloudHost.start(.init(looksBefore: 0))
        #expect(await signIn(at: host) == .signedIn)
        let access = NextcloudAccess.stored
        host.stop()
        #expect(GPodderSync().disconnect(shelf: nil) && nothingIsKept())
        #expect(await NextcloudSignIn.signedOut(with: access)
            == String(localized: "You are signed out here. Your Nextcloud still lists Mär. You can remove Mär there under Security."))
    }

    @Test("a password the person typed is never given back")
    func aTypedPasswordStays() async throws {
        let host = try await NextcloudHost.start()
        defer { host.stop() }
        #expect(Self.keep(host.server.url().absoluteString, "anna", "gp-value-7"))
        #expect(NextcloudAccess.stored == nil)
        #expect(await NextcloudSignIn.signedOut(with: NextcloudAccess.stored) == nil)
        #expect(host.asked.isEmpty)
    }

    @Test("a fetched access that signs in no more goes back: a password of the person's own, another account", arguments: [
        ("anna", "gp-value-7"), ("berta", "gp-value-9"),
    ])
    func anotherSignInTakesItsPlace(user: String, word: String) async throws {
        let host = try await NextcloudHost.start(.init(looksBefore: 0))
        defer { host.stop() }
        #expect(await signIn(at: host) == .signedIn)
        #expect(NextcloudSignIn.settle() == nil && NextcloudAccess.stored != nil, "the access in use was given back")
        let access = NextcloudAccess.stored
        #expect(Self.keep(AppStorageKeys.gpodderServerURLValue, user, word))
        #expect(NextcloudAccess.stored == nil, "it would be given back in the name of another sign-in")
        // Kept once more, so the way back can be waited for here.
        #expect(access?.store() == true)
        await NextcloudSignIn.settle()?.value // may be nil: then the access still stands and the next line says so
        #expect(host.now.issued.isEmpty && NextcloudAccess.stored == nil)
        #expect(AppStorageKeys.gpodderStoredPassword == Secret(word))
    }

    // MARK: - A public address without encryption

    /// The stand-in under a name of this Mac the app reads as a public
    /// address: the short form of the loopback address.
    private func signedInInTheOpen(_ host: NextcloudHost) async throws -> String {
        let address = host.server.url(host: "127.1").absoluteString
        try #require(CleartextAddress.reach(of: address) == .public, "the precondition: the app reads it as public")
        CleartextConsent.give(address)
        let outcome = await NextcloudSignIn.run(at: host.server.url(host: "127.1"), open: { _ in }, keep: Self.keep, wait: {})
        try #require(outcome == .signedIn && host.now.issued == ["app-1"], "the precondition: signed in with the consent, \(outcome)")
        try #require(NextcloudAccess.stored?.address == address)
        return address
    }

    private var stillListed: String { String(localized: "You are signed out here. Your Nextcloud still lists Mär. You can remove Mär there under Security.") }

    @Test("a sign-out from a public address without encryption gives the access back under the consent it was fetched with, and that ends with it")
    func theSignOutInTheOpenGivesItBack() async throws {
        let host = try await NextcloudHost.start(.init(looksBefore: 0))
        defer { host.stop() }
        let address = try await signedInInTheOpen(host)
        let access = NextcloudAccess.stored
        #expect(GPodderSync().disconnect(shelf: nil))
        #expect(await NextcloudSignIn.signedOut(with: access) == nil, "the access was not given back")
        #expect(host.now.issued.isEmpty, "the server still takes the access")
        #expect(!CleartextConsent.isGiven(address), "the consent outlived the sign-out")
    }

    nonisolated enum Next: CaseIterable, Sendable { case typedElsewhere, inTheBrowser }

    @Test("another account in its place gives it back the same way", arguments: Next.allCases)
    func anotherAccountInTheOpen(_ next: Next) async throws {
        let host = try await NextcloudHost.start(.init(looksBefore: 0)), other = try await NextcloudHost.start(.init(looksBefore: 0))
        defer { host.stop(); other.stop() }
        let address = try await signedInInTheOpen(host)
        switch next {
        case .typedElsewhere: #expect(Self.keep(other.server.url().absoluteString, "berta", "gp-value-9"))
        case .inTheBrowser: #expect(await signIn(at: other) == .signedIn)
        }
        await eventually("the access goes back") { host.now.issued.isEmpty }
        #expect(!CleartextConsent.isGiven(address), "the consent outlived the account")
        #expect(NextcloudAccess.stored == (next == .inTheBrowser ? NextcloudAccess(address: other.server.url().absoluteString, user: "anna", password: "app-1") : nil))
    }

    @Test("without the consent nothing is sent, and the sentence says where the access stands")
    func withoutTheConsentNothingIsSent() async throws {
        let host = try await NextcloudHost.start(.init(looksBefore: 0))
        defer { host.stop() }
        CleartextConsent.forget(try await signedInInTheOpen(host))
        let access = NextcloudAccess.stored, before = host.asked.count
        #expect(GPodderSync().disconnect(shelf: nil))
        #expect(await NextcloudSignIn.signedOut(with: access) == stillListed)
        #expect(host.asked.count == before, "a password went in the open without the consent")
    }

    @Test("a server that does not answer changes nothing about the sentence, and the consent ends all the same")
    func withoutAnAnswerInTheOpen() async throws {
        let host = try await NextcloudHost.start(.init(looksBefore: 0))
        let address = try await signedInInTheOpen(host)
        let access = NextcloudAccess.stored
        host.stop()
        #expect(GPodderSync().disconnect(shelf: nil))
        #expect(await NextcloudSignIn.signedOut(with: access) == stillListed)
        #expect(!CleartextConsent.isGiven(address))
    }
}
#endif
