// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Combine
import Foundation
import OSLog
import Testing
@testable import Maer

/// The single sign-on through the real `connectWithSSO()` and the flow
/// session against the loopback stand-in (`ABSLoopback`, its routes
/// rebuilt from the server's source, not recorded). The provider's page is
/// a window that comes back at once with the state the page carried.
@MainActor
@Suite(.serialized)
struct ABSSSOSignInTests {
    /// Comes back from the provider's page with a code and the page's state.
    private struct ReturningWindow: SignInWindow {
        var state: (URL) -> String? = { page in
            URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value
        }
        func signIn(at page: URL, returnScheme: String) async throws -> URL {
            URL(string: "\(returnScheme)://oauth?code=c0de&state=\(state(page) ?? "")")!
        }
    }

    private func signedIn(to address: String) -> AuthViewModel {
        AuthViewModel(read: { key in
            switch key {
            case KeychainKey.serverURL: return .value(Secret(address))
            case KeychainKey.apiToken: return .value("token-of-a")
            default: return .missing
            }
        })
    }

    @Test("SSO signs in through the flow: start, exchange with the cookie of the start, then the same ending as with a password")
    func ssoSignsInThroughTheFlow() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let server = try await ABSLoopback.start(login: .refuse, libraries: .accept, singleSignOn: .token("token-sso"))
        defer { server.stop() }
        let auth = signedIn(to: "https://abs.a.example")
        auth.serverURLString = server.address
        await auth.connectWithSSO(window: ReturningWindow())
        let seen = server.requests
        #expect(seen.map(\.path) == ["/auth/openid", "/auth/openid/callback", "/api/libraries", "/api/me"],
                "\(seen.map(\.path)) \(server.diagnosis)")
        #expect(seen.first?.authorization == nil && seen.first?.cookie == nil, "the start carried a token or a cookie")
        #expect(seen.dropFirst().first?.cookie?.contains("connect.sid=flow-") == true, "the exchange lost the cookie of the start")
        #expect(auth.errorMessage == nil, "\(String(describing: auth.errorMessage))")
        #expect(auth.apiClient.baseURL.absoluteString == server.address && auth.apiClient.token == "token-sso")
        #expect(KeychainStore.load(forKey: KeychainKey.apiToken) == "token-sso")
    }

    @Test("After the flow the shared store holds no cookie of the server, and later requests carry none")
    func theFlowLeavesNoCookieBehind() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let server = try await ABSLoopback.start(login: .refuse, libraries: .accept, singleSignOn: .token("token-sso"))
        defer { server.stop() }
        // Cookies belong to the host, not the port: a cookie an earlier run
        // left for the loopback host would read as this flow's.
        let url = try #require(URL(string: server.address))
        for cookie in HTTPCookieStorage.shared.cookies(for: url) ?? [] { HTTPCookieStorage.shared.deleteCookie(cookie) }
        #expect((HTTPCookieStorage.shared.cookies(for: url) ?? []).isEmpty, "the precondition: no cookie of the host before the flow")
        let auth = signedIn(to: "https://abs.a.example")
        auth.serverURLString = server.address
        await auth.connectWithSSO(window: ReturningWindow())
        // The precondition: the server set its cookies and the flow carried them.
        let exchange = server.requests.dropFirst().first?.cookie ?? ""
        for name in ["connect.sid", "auth_method", "auth_state", "auth_cb"] {
            #expect(exchange.contains("\(name)="), "the exchange did not carry \(name): \(server.diagnosis)")
        }
        let shared = (HTTPCookieStorage.shared.cookies(for: url) ?? []).map(\.name)
        let flowCookies = ["connect.sid", "auth_method", "auth_state", "auth_cb", "openid_id_token"]
        #expect(shared.allSatisfy { !flowCookies.contains($0) }, "the shared store keeps \(shared)")
        let after = server.requests.dropFirst(2)
        #expect(!after.isEmpty && after.allSatisfy { $0.cookie == nil }, "a later request carried \(after.map(\.cookie))")
    }

    @Test("With an expiring access and no renewal token SSO does not sign in and says the server needs the renewal")
    func noLongLivedTokenNoSignIn() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let server = try await ABSLoopback.start(login: .refuse, libraries: .accept, singleSignOn: .accessOnly)
        defer { server.stop() }
        let auth = signedIn(to: "https://abs.a.example")
        auth.serverURLString = server.address
        await auth.connectWithSSO(window: ReturningWindow())
        #expect(server.requests.map(\.path) == ["/auth/openid", "/auth/openid/callback"], "\(server.diagnosis)")
        #expect(auth.errorMessage == AuthViewModel.sentence(for: .needsRenewal))
        #expect(auth.apiClient.baseURL.absoluteString == "https://abs.a.example" && auth.apiClient.token == "token-of-a")
    }

    @Test("A foreign state in the return does not sign in and does not ask for the exchange")
    func aForeignReturnSignsNobodyIn() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let server = try await ABSLoopback.start(login: .refuse, libraries: .accept, singleSignOn: .token("token-sso"))
        defer { server.stop() }
        let auth = signedIn(to: "https://abs.a.example")
        auth.serverURLString = server.address
        await auth.connectWithSSO(window: ReturningWindow(state: { _ in "another-flow" }))
        #expect(server.requests.map(\.path) == ["/auth/openid"], "\(server.diagnosis)")
        #expect(auth.errorMessage == AuthViewModel.sentence(for: .foreignState))
        #expect(auth.apiClient.token == "token-of-a")
    }

    @Test("An exchange without the cookie of the start (another flow) gives the sentence for No session")
    func anExchangeOfAnotherFlowIsUnknown() async throws {
        let server = try await ABSLoopback.start(login: .refuse, libraries: .accept, singleSignOn: .token("token-sso"))
        defer { server.stop() }
        let started = HTTP.SignInFlow()
        let other = HTTP.SignInFlow()
        defer { started.close(); other.close() }
        let flow = ABSSSOFlow(fetch: { request in
            try await (request.url?.path.hasSuffix("/callback") == true ? other : started).data(for: request)
        }, window: ReturningWindow())
        let url = try #require(URL(string: server.address))
        await #expect(throws: ABSSSO.Failure.flowUnknown) { try await flow.run(server: url) }
        #expect(server.requests.map(\.path) == ["/auth/openid", "/auth/openid/callback"], "\(server.diagnosis)")
        #expect(server.requests.last?.cookie == nil)
        #expect(!AuthViewModel.sentence(for: .flowUnknown).isEmpty)
    }

    @Test("The server does not allow the return: sentence, no sign-in")
    func aRefusedReturnAddressIsSaid() async throws {
        let server = try await ABSLoopback.start(login: .refuse, libraries: .accept, singleSignOn: .token("token-sso"))
        defer { server.stop() }
        let flow = HTTP.SignInFlow()
        defer { flow.close() }
        // An address the server does not list: since the app returns to
        // maer://oauth, the address of the server's own app is such one.
        var request = URLRequest(url: try #require(URL(string: "\(server.address)/auth/openid?redirect_uri=audiobookshelf://oauth&response_type=code")))
        request.httpMethod = "GET"
        let (body, response) = try await flow.data(for: request)
        #expect(throws: ABSSSO.Failure.returnAddressRefused) {
            try ABSSSO.providerPage(status: response.statusCode, location: response.value(forHTTPHeaderField: "Location"), body: body)
        }
    }

    @Test("An SSO token of another user on the same server is an account switch")
    func anotherUserBySSOIsAnAccountSwitch() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let snapshotURL = try #require(WidgetSnapshot.snapshotURL)
        let keptSnapshot = try? Data(contentsOf: snapshotURL)
        defer {
            if let keptSnapshot { try? keptSnapshot.write(to: snapshotURL) } else { try? FileManager.default.removeItem(at: snapshotURL) }
        }
        let server = try await ABSLoopback.start(login: .refuse, libraries: .accept, userId: "user-b",
                                                 singleSignOn: .token("token-sso"))
        defer { server.stop() }
        let sameServer = server.address.replacingOccurrences(of: "http://", with: "https://")
        for (storedUser, switches) in [("user-a", true), ("user-b", false)] {
            AppStorageKeys.set(storedUser, for: AppStorageKeys.absSignedInUser)
            WidgetSnapshot(itemId: "li_former", title: "Titel", author: nil, fraction: 0.5, remainingText: nil, isPlaying: false).save()
            #expect(WidgetSnapshot.load() != nil, "the precondition: a title of the account before")
            let auth = signedIn(to: sameServer)
            auth.serverURLString = server.address
            await auth.connectWithSSO(window: ReturningWindow())
            #expect(auth.errorMessage == nil, "\(storedUser): \(String(describing: auth.errorMessage)) \(server.diagnosis)")
            #expect((WidgetSnapshot.load() == nil) == switches, "\(storedUser): the title of the account before")
            #expect(AppStorageKeys.string(AppStorageKeys.absSignedInUser) == "user-b")
        }
    }

    /// The way that runs is the one whose button shows the progress: the
    /// view model names it while it runs and names none before and after,
    /// for the password sign-in and for the single sign-on.
    @Test("The busy indicator belongs to the triggering button: Connect runs as connect, SSO as singleSignOn")
    func theRunningWayIsTheOneThatWasPressed() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let server = try await ABSLoopback.start(login: .accept("token-pw"), libraries: .accept, singleSignOn: .token("token-sso"))
        defer { server.stop() }

        let password = signedIn(to: "https://abs.a.example")
        password.serverURLString = server.address
        password.loginMode = .password
        password.username = "hoerer"
        password.password = "passwort"
        var seenByPassword: [AuthViewModel.SignInWay?] = []
        let watchingPassword = password.$running.sink { seenByPassword.append($0) }
        await password.connect()
        watchingPassword.cancel()
        #expect(password.errorMessage == nil, "the precondition: the password sign-in went through \(server.diagnosis)")
        #expect(seenByPassword == [nil, .connect, nil], "\(seenByPassword)")

        let sso = signedIn(to: "https://abs.a.example")
        sso.serverURLString = server.address
        var seenBySSO: [AuthViewModel.SignInWay?] = []
        let watchingSSO = sso.$running.sink { seenBySSO.append($0) }
        await sso.connectWithSSO(window: ReturningWindow())
        watchingSSO.cancel()
        #expect(sso.errorMessage == nil, "the precondition: the single sign-on went through \(server.diagnosis)")
        #expect(seenBySSO == [nil, .singleSignOn, nil], "\(seenBySSO)")

        #expect(AuthViewModel.showsProgress(.singleSignOn, running: .singleSignOn))
        #expect(!AuthViewModel.showsProgress(.connect, running: .singleSignOn))
        #expect(!AuthViewModel.showsProgress(.singleSignOn, running: .connect))
        #expect(!AuthViewModel.showsProgress(.connect, running: nil))
    }

    /// Fails with an error that is neither a step of the flow nor a cancel.
    private struct BrokenWindow: SignInWindow {
        func signIn(at page: URL, returnScheme: String) async throws -> URL {
            throw URLError(.cannotConnectToHost)
        }
    }

    /// The lines of the library log since a moment that begin with `prefix`.
    private func logged(since: Date, prefix: String) throws -> [String] {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        return try store.getEntries(at: store.position(date: since)).compactMap { $0 as? OSLogEntryLog }
            .filter { $0.subsystem == AppLogSubsystem.value && $0.category == "library" }
            .map(\.composedMessage).filter { $0.hasPrefix(prefix) }
    }

    @Test("Every outcome of the sign-in writes a line: signed in, not adopted, error outside the flow")
    func everyOutcomeOfASignInIsLogged() async throws {
        let stand = ABSSignInSwitchTests.Stand()
        defer { stand.restore() }
        let accepting = try await ABSLoopback.start(login: .refuse, libraries: .accept, singleSignOn: .token("token-sso"))
        defer { accepting.stop() }
        let since = Date()
        let auth = signedIn(to: "https://abs.a.example")
        auth.serverURLString = accepting.address
        await auth.connectWithSSO(window: ReturningWindow())
        #expect(auth.errorMessage == nil, "the precondition: the sign-in went through \(accepting.diagnosis)")
        let taken = try logged(since: since, prefix: "AUTH signed in")
        #expect(taken.contains { $0.contains("host=127.0.0.1") }, "\(taken)")

        let refusing = try await ABSLoopback.start(login: .refuse, libraries: .refuse, singleSignOn: .token("token-sso"))
        defer { refusing.stop() }
        let notTaken = signedIn(to: "https://abs.a.example")
        notTaken.serverURLString = refusing.address
        await notTaken.connectWithSSO(window: ReturningWindow())
        #expect(notTaken.errorMessage != nil, "the precondition: the libraries refused the token")
        let refused = try logged(since: since, prefix: "AUTH sign-in not taken")
        #expect(refused.contains { $0.contains("host=127.0.0.1") && $0.contains("reason=") }, "\(refused)")

        let broken = signedIn(to: "https://abs.a.example")
        broken.serverURLString = accepting.address
        await broken.connectWithSSO(window: BrokenWindow())
        #expect(broken.errorMessage != nil, "the precondition: the window failed")
        let failed = try logged(since: since, prefix: "AUTH sso failed")
        #expect(failed.contains { $0.contains("host=127.0.0.1") && $0.contains("reason=") }, "\(failed)")
    }
}
#endif
