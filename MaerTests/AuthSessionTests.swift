// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// 🔴 **Credentials are deleted by the user, never by a server answer.**
/// A homeserver coming back up answers 401 for minutes; the stored access
/// stays, and only the person's own sign-out takes it.
@MainActor
@Suite(.ownStores)
struct AuthSessionTests {
    /// Signed in from the stores of the case.
    private func signedIn(to address: String) -> AuthViewModel {
        KeychainStore.save(address, forKey: KeychainKey.serverURL)
        KeychainStore.save("SECRET-TOKEN", forKey: KeychainKey.apiToken)
        return AuthViewModel()
    }

    @Test("refused requests leave the stored access and doubt the session")
    func unauthorizedNeverDeletesTheToken() async throws {
        // Refuses `/api/me` too: an answer there would end the doubt.
        let server = try await LoopbackServer.start { _ in .answer(.status(401)) }
        defer { server.stop() }
        let auth = signedIn(to: server.url().absoluteString)
        try #require(auth.isLoggedIn, "the precondition: signed in from the stores of the case")
        for _ in 0..<2 {
            await #expect(throws: APIError.self) { _ = try await auth.apiClient.fetchLibraries() }
        }
        #expect(auth.sessionSuspect, "a refused request raised no doubt")
        #expect(auth.isLoggedIn, "a refused request signed out")
        #expect(KeychainStore.load(forKey: KeychainKey.apiToken) == "SECRET-TOKEN", "a refused request deleted the access")
        #expect(auth.apiClient.token == "SECRET-TOKEN")
    }

    @Test("the probe separates 'server not there' from 'server says no'")
    func probeSeparatesUnreachableFromRejected() async {
        // Without a token the question is answered without asking the network.
        let client = APIClient(baseURL: URL(string: "https://example.invalid")!, token: nil)
        #expect(await client.probeAuthorization() == .rejected)
        // With a token but an unreachable host: UNREACHABLE. Exactly the
        // restart window in which nothing may be touched.
        let offline = APIClient(baseURL: URL(string: "https://127.0.0.1:9")!, token: "T")
        #expect(await offline.probeAuthorization() == .unreachable)
    }

    @Test("a probe that ends nowhere says in the log why: the status answered, or the reason nothing came")
    func theProbeSaysWhyItFailed() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(503)) }
        defer { server.stop() }
        let since = Date()
        #expect(await APIClient(baseURL: server.url(), token: "T").probeAuthorization() == .unreachable)
        let gone = try await LoopbackServer.start { _ in .hangUp }
        defer { gone.stop() }
        #expect(await APIClient(baseURL: gone.url(), token: "T").probeAuthorization() == .unreachable)
        let lines = try AppLogLines.library(since: since, prefix: "AUTH probe ")
        #expect(lines.contains { $0.contains("status=503") }, "\(lines)")
        #expect(lines.contains { $0.contains("reason=") }, "\(lines)")
    }

    @Test("a sign-in that worked ends the doubt, also one that already offered a new sign-in")
    func successfulSignInClearsTheDoubt() async throws {
        let server = try await ABSLoopback.start(login: .accept("token-new"), libraries: .accept, userId: "u1")
        defer { server.stop() }
        let auth = signedIn(to: server.address)
        // The user is known, so the sign-in does not ask with the stored
        // access; an answer to that would end the doubt by itself.
        AppStorageKeys.set("u1", for: AppStorageKeys.absSignedInUser)
        auth._seedSessionState(rejected: true)
        try #require(auth.sessionSuspect && auth.needsReauth, "the precondition: the session is in doubt")
        auth.username = "hoerer"
        auth.password = "passwort"
        await auth.connect()
        #expect(auth.errorMessage == nil, "\(auth.errorMessage ?? "") \(server.diagnosis)")
        #expect(!server.requests.contains { $0.authorization?.contains("SECRET-TOKEN") == true },
                "the precondition: no request of the sign-in before ended the doubt")
        #expect(!auth.sessionSuspect && !auth.needsReauth, "the banner outlived the fresh sign-in")
        #expect(KeychainStore.load(forKey: KeychainKey.apiToken) == "token-new")
    }
}
#endif
