// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A 401 on the key path, which the app asks without a token: an older
/// service answers it with the Bearer scheme and its JSON reason (measured
/// on v0.1 and v0.2), and that is an older service. Any other 401 there, a
/// login in front of the service among them, stays a status.
struct MaerSyncKey401Tests {
    private let oldBody = Data("{\"reason\": \"not authorized\"}".utf8)
    private let html = Data("<html><body>401 Authorization Required</body></html>".utf8)

    private func failure(_ reply: MaerSyncReply) -> MaerSyncFailure? {
        do { _ = try MaerSyncAnswer.serviceKey(reply); return nil } catch { return error as? MaerSyncFailure }
    }

    @Test("the reply reads WWW-Authenticate, in any case")
    func theReplyReadsTheScheme() throws {
        let url = URL(string: "https://sync.example.test/v2/key")!
        let response = try #require(HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil,
                                                    headerFields: ["www-authenticate": "Bearer"]))
        #expect(MaerSyncReply(response, body: oldBody).authenticate == "Bearer")
    }

    @Test("the older service: Bearer and a JSON reason is older, in any case of the scheme")
    func theOlderService() {
        #expect(failure(MaerSyncReply(status: 401, authenticate: "Bearer", body: oldBody)) == .serviceIsOlder)
        #expect(failure(MaerSyncReply(status: 401, authenticate: "bearer realm=\"maer\"", body: oldBody)) == .serviceIsOlder)
    }

    @Test("every other 401 stays a status: Basic, Bearer with HTML, no scheme")
    func everyOther401IsAStatus() {
        #expect(failure(MaerSyncReply(status: 401, authenticate: "Basic realm=\"proxy\"", body: html)) == .status(401), "a login in front")
        #expect(failure(MaerSyncReply(status: 401, authenticate: "Basic realm=\"proxy\"", body: oldBody)) == .status(401),
                "Basic with a reason is no Mär Sync answer")
        #expect(failure(MaerSyncReply(status: 401, authenticate: "Bearer", body: html)) == .status(401), "an OAuth proxy")
        #expect(failure(MaerSyncReply(status: 401, body: oldBody)) == .status(401), "no scheme")
        #expect(failure(MaerSyncReply(status: 426)) == .serviceIsOlder, "426 stays older")
    }

    @Test("a sign-in at an older service says it is older; at a login in front it says the status")
    @MainActor
    func theSignIn() async throws {
        for (headers, body, expected) in [
            (["WWW-Authenticate": "Bearer"], oldBody, MaerSyncSignIn.Outcome.serviceIsOlder),
            (["WWW-Authenticate": "Basic realm=\"proxy\""], html, .answeredWithError(status: 401)),
        ] {
            let base = URL(string: "https://\(UUID().uuidString.lowercased()).test")!
            let account = try #require(ServiceKeyPin.account(for: base))
            defer { KeychainStore.delete(forKey: account) }
            let service = MaerSyncTunnelTests.FakeService()
            await service.set(keyUnauthorized: (headers, body))
            let door = MaerSyncHTTP(tunnels: MaerSyncTunnels { try await service.answer($0) }) { try await service.answer($0) }
            let outcome = await MaerSyncSignIn.perform(address: base.absoluteString, owner: "owner-a",
                                                       password: "ein langes passwort", device: "dev-a", transport: door)
            #expect(outcome == expected, "\(headers): \(outcome)")
            #expect(await service.innerTargets.isEmpty, "no session, no salt, no token")
        }
    }
}
#endif
