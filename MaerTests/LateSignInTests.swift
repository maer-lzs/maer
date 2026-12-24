// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The answer of a sign-in that comes after the person signed out, or after
/// they signed in again, stores nothing and says nothing.
extension SignOutSuites {
@MainActor
@Suite("A sign-in answered late", .serialized, .ownStores)
struct LateSignInTests {
    /// Holds the answers of a server until the case opens it; open, it stays.
    nonisolated private final class Gate: Sendable {
        private let closed = DispatchSemaphore(value: 0)
        func open() { closed.signal() }
        /// A case that fails before it opens ends all the same.
        func pass() {
            _ = closed.wait(timeout: .now() + 30)
            closed.signal()
        }
    }

    /// A server of Audiobookshelf that takes every sign-in with `access` and
    /// holds its answer at `path`, with `refuses` its no to the password.
    private struct Held {
        let server: LoopbackServer
        let gate = Gate()
        let access = "access-\(UUID().uuidString)"
        let path: String
        var address: String { server.url().absoluteString }

        init(at path: String, refuses: Bool = false) async throws {
            self.path = path
            server = try await LoopbackServer.start { [gate, access] request in
                if request.path == path { gate.pass() }
                switch request.path {
                case "/login": return refuses ? .answer(.status(401)) : .answer(.json(#"{"user":{"id":"u","token":"\#(access)"}}"#))
                case "/api/me": return .answer(.json(#"{"id":"u"}"#))
                default: return .answer(.json(#"{"libraries":[]}"#))
                }
            }
        }

        /// Until the server holds the answer.
        func isAsked() async {
            await eventually("the server is asked at \(path)") { server.requests.contains { $0.path == path } }
        }
    }

    private func model() -> AuthViewModel {
        AuthViewModel(syncQueue: SyncQueue(storage: SyncQueueSwitchTests.Storage(), defaults: AppStorageKeys.store))
    }

    /// Fills the form and presses the button.
    private func press(_ auth: AuthViewModel, at address: String) -> Task<Void, Never> {
        auth.serverURLString = address
        auth.loginMode = .password
        auth.username = "listener"
        auth.password = UUID().uuidString
        return Task { await auth.connect() }
    }

    /// Nobody is signed in, now and at the next start, and nothing is said.
    private func expectSignedOut(_ auth: AuthViewModel) {
        #expect(!auth.isLoggedIn && auth.apiClient.token == nil, "the late answer signs in again")
        #expect(auth.errorMessage == nil, "a sign-in that is over speaks: \(auth.errorMessage ?? "-")")
        #expect(KeychainStore.read(forKey: KeychainKey.apiToken) == .missing, "the late answer stores its access")
        #expect(KeychainStore.read(forKey: KeychainKey.apiAccess) == .missing, "the late answer stores its sign-in")
        #expect(!model().isLoggedIn, "the next start is signed in")
    }

    private func expectSignedIn(_ auth: AuthViewModel, to held: Held) {
        #expect(auth.isLoggedIn && auth.apiClient.token == Secret(held.access), "the older sign-in stands")
        #expect(auth.apiClient.baseURL.absoluteString == held.address)
        #expect(KeychainStore.read(forKey: KeychainKey.apiToken).secret == Secret(held.access), "the older sign-in is stored")
        #expect(KeychainStore.read(forKey: KeychainKey.serverURL).secret == Secret(held.address))
        #expect(auth.errorMessage == nil, "\(auth.errorMessage ?? "-")")
        #expect(!auth.isLoading)
    }

    // MARK: Audiobookshelf

    @Test("signed out while the server still answers the sign-in: the person stays signed out, whichever answer was on its way",
          arguments: ["/login", "/api/libraries", "/api/me"])
    func aSignOutEndsTheSignIn(path: String) async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let held = try await Held(at: path)
        defer { held.server.stop() }
        ABSStoredAccessTests.SignIn(address: held.address).store()
        let auth = model()
        try #require(auth.isLoggedIn, "the precondition: a session that is signed in to again")
        let late = press(auth, at: held.address)
        await held.isAsked()
        auth.logout()
        #expect(!auth.isLoading, "the form waits for a sign-in that is over")
        held.gate.open()
        await late.value
        expectSignedOut(auth)
    }

    @Test("signed out while the server still refuses the sign-in: the refusal is not said")
    func aLateRefusalIsNotSaid() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let held = try await Held(at: "/login", refuses: true)
        defer { held.server.stop() }
        ABSStoredAccessTests.SignIn(address: held.address).store()
        let auth = model()
        let late = press(auth, at: held.address)
        await held.isAsked()
        auth.logout()
        held.gate.open()
        await late.value
        expectSignedOut(auth)
    }

    @Test("two sign-ins at once: the one pressed last stands, whichever server answers last", arguments: [true, false])
    func theNewestSignInStands(theOlderAnswersLast: Bool) async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let older = try await Held(at: "/api/libraries"), newer = try await Held(at: "/api/libraries")
        defer { older.server.stop(); newer.server.stop() }
        let auth = model()
        let first = press(auth, at: older.address)
        await older.isAsked()
        let second = press(auth, at: newer.address)
        await newer.isAsked()
        if theOlderAnswersLast {
            newer.gate.open()
            await second.value
            expectSignedIn(auth, to: newer)
            older.gate.open()
            await first.value
        } else {
            older.gate.open()
            await first.value
            #expect(!auth.isLoggedIn, "the older sign-in stands, though another one was pressed")
            #expect(auth.isLoading, "the form does not wait for the sign-in that runs")
            newer.gate.open()
            await second.value
        }
        expectSignedIn(auth, to: newer)
    }

    @Test("a doubt that begins while a sign-in runs ends with it, and so does its sentence")
    func aSignInEndsTheSentenceOfTheDoubt() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let held = try await Held(at: "/api/libraries")
        defer { held.server.stop() }
        ABSStoredAccessTests.SignIn(address: held.address).store()
        // Known, so the server is not asked with the access of before: its
        // answer would end the doubt by itself.
        AppStorageKeys.set("u", for: AppStorageKeys.absSignedInUser)
        let auth = model()
        let signingIn = press(auth, at: held.address)
        await held.isAsked()
        auth._seedSessionState(rejected: false)
        held.gate.open()
        await signingIn.value
        #expect(!auth.sessionSuspect)
        expectSignedIn(auth, to: held)
    }

    @Test("a probe answered after the doubt has ended takes no other sentence away")
    func aLateProbeLeavesTheSentence() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let held = try await Held(at: "/api/me")
        defer { held.server.stop() }
        ABSStoredAccessTests.SignIn(address: held.address).store()
        let auth = model()
        auth._seedSessionState(rejected: false)
        let probing = Task { await auth.probeSession() }
        await held.isAsked()
        // Another request went through meanwhile, then a sign-in failed.
        auth.apiClient.onAuthorized?()
        try #require(!auth.sessionSuspect, "the precondition: the doubt is over")
        auth.errorMessage = "of a sign-in"
        held.gate.open()
        await probing.value
        #expect(auth.errorMessage == "of a sign-in", "the late answer removed a sentence that is not its own")
    }

    /// Comes back from the provider's page only after what happened meanwhile.
    private struct SlowWindow: SignInWindow {
        let meanwhile: @MainActor () async -> Void
        func signIn(at page: URL, returnScheme: String) async throws -> URL {
            await meanwhile()
            let state = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
            return URL(string: "\(returnScheme)://oauth?code=c0de&state=\(state)")!
        }
    }

    @Test("signed out while the page of the single sign-on is open: the person stays signed out")
    func aSignOutEndsTheSingleSignOn() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let server = try await ABSLoopback.start(login: .refuse, libraries: .accept, singleSignOn: .token("token-sso"))
        defer { server.stop() }
        ABSStoredAccessTests.SignIn(address: server.address).store()
        let auth = model()
        auth.serverURLString = server.address
        await auth.connectWithSSO(window: SlowWindow { auth.logout() })
        #expect(server.requests.contains { $0.path == "/auth/openid" }, "the precondition: \(server.diagnosis)")
        expectSignedOut(auth)
    }

    @Test("signed in with a password while the page of the single sign-on is open: that sign-in stands")
    func theNewestSignInStandsOverTheSingleSignOn() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let server = try await ABSLoopback.start(login: .refuse, libraries: .accept, singleSignOn: .token("token-sso"))
        defer { server.stop() }
        let newer = try await Held(at: "/login")
        defer { newer.server.stop() }
        newer.gate.open()
        let auth = model()
        auth.serverURLString = server.address
        await auth.connectWithSSO(window: SlowWindow { await press(auth, at: newer.address).value })
        #expect(server.requests.contains { $0.path == "/auth/openid" }, "the precondition: \(server.diagnosis)")
        expectSignedIn(auth, to: newer)
    }

    // MARK: Mär Sync

    /// Where the other suites sign in, as the same account: the runners of
    /// the app follow a sign-in.
    private static let service = "https://sync.example.test"

    private func ask(_ transport: MaerSyncCarrierTests.FakeTransport, changing: Bool, as owner: String = "probe") async -> MaerSyncSignIn.Outcome {
        changing
            ? await MaerSyncSignIn.changePassword(address: Self.service, owner: owner, current: "ein langes passwort", new: "ein anderes langes passwort",
                                                  repeated: "ein anderes langes passwort", device: "dev-a", transport: transport)
            : await MaerSyncSignIn.perform(address: Self.service, owner: owner, password: "ein langes passwort", device: "dev-a", transport: transport)
    }

    private func isSignedIn(_ outcome: MaerSyncSignIn.Outcome) -> Bool {
        if case .signedIn = outcome { true } else { false }
    }

    @Test("signed out of Mär Sync while a sign-in or a new password is on its way: its answer signs nobody in and leaves no feed key",
          arguments: [false, true])
    func aSignOutEndsTheSignInAtTheService(changing: Bool) async throws {
        defer { MaerSyncSignOutReadBackTests.sessionReadsTheAppAgain() }
        let base = try #require(URL(string: Self.service))
        try #require(MaerSyncSignIn.store(MaerSyncAccess(baseURL: base, token: "token-before"), owner: "probe"))
        let transport = MaerSyncCarrierTests.FakeTransport()
        transport.beforeTheToken = { MaerSyncSignIn.signOut() }
        let outcome = await ask(transport, changing: changing)
        #expect(!isSignedIn(outcome), "the late answer signs in again")
        #expect(FeedKeyStore.held(for: base) == nil, "the late answer leaves its feed key")
    }

    @Test("two sign-ins to Mär Sync at once: the answer of the older one signs nobody in")
    func theNewestSignInStandsAtTheService() async {
        defer { MaerSyncSignOutReadBackTests.sessionReadsTheAppAgain() }
        let transport = MaerSyncCarrierTests.FakeTransport()
        var newer: MaerSyncSignIn.Outcome?
        transport.beforeTheToken = { newer = await self.ask(MaerSyncCarrierTests.FakeTransport(), changing: false, as: "owner-b") }
        let older = await ask(transport, changing: false)
        #expect(newer.map(isSignedIn) == true, "the sign-in pressed last does not stand")
        #expect(!isSignedIn(older), "the older sign-in goes over the newer one")
    }

    // MARK: Pinchflat

    /// A Pinchflat server with one channel that answers behind its gate.
    private func pinchflat(_ gate: Gate) async throws -> LoopbackServer {
        try await LoopbackServer.start { _ in
            gate.pass()
            return .answer(.json(#"<opml version="2.0"><body><outline type="rss" text="Channel" xmlUrl="https://tube.example/sources/1/feed.xml"/></body></opml>"#))
        }
    }

    private func signIn(at server: LoopbackServer, token: String) -> Task<Bool, any Error> {
        Task {
            try await PinchflatClient.signIn(url: server.url(), typedToken: token, typedUser: "", password: "", passwordToStore: { "" })
        }
    }

    @Test("Pinchflat disconnected while its server still answers: nothing is connected again")
    func aDisconnectEndsTheSignInAtPinchflat() async throws {
        let gate = Gate()
        let server = try await pinchflat(gate)
        defer { server.stop() }
        try #require(PinchflatClient.setServer(url: server.url(), routeToken: "before", user: nil, password: nil))
        let late = signIn(at: server, token: "late")
        await eventually("the server is asked") { !server.requests.isEmpty }
        PinchflatClient.disconnect()
        gate.open()
        await #expect(throws: CancellationError.self) { _ = try await late.value }
        #expect(PinchflatClient.serverURL == nil, "the late answer connects the server again")
        #expect(PinchflatClient.routeToken(host: "127.0.0.1") == nil, "the late answer stores its token")
    }

    @Test("two sign-ins to Pinchflat at once: the answer of the older one stores nothing")
    func theNewestSignInStandsAtPinchflat() async throws {
        let gate = Gate(), open = Gate()
        open.open()
        let older = try await pinchflat(gate), newer = try await pinchflat(open)
        defer { older.stop(); newer.stop() }
        let late = signIn(at: older, token: "older")
        await eventually("the older server is asked") { !older.requests.isEmpty }
        #expect(try await signIn(at: newer, token: "newer").value)
        gate.open()
        await #expect(throws: CancellationError.self) { _ = try await late.value }
        #expect(PinchflatClient.serverURL == newer.url(), "the older server stands")
        #expect(PinchflatClient.routeToken(host: "127.0.0.1") == "newer", "the older token stands")
    }
}
}
#endif
