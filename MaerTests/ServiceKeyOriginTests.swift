// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The service key of Mär Sync is asked at the address the person typed
/// and held for it: a redirect to another host would hold that host's key
/// for this address, so the key's question follows no redirect off its
/// origin. A pin this device cannot read now is no pin: the sign-in stops
/// instead of holding the key on offer over it.
@MainActor
struct ServiceKeyOriginTests {
    @Test("a redirect of the key's question is followed only to the same scheme, host and port")
    func sameOrigin() throws {
        let base = try #require(URL(string: "https://sync.example:8443/maer"))
        #expect(RedirectGuard.isSameOrigin(try #require(URL(string: "https://sync.example:8443/maer/v2/key")), as: base))
        #expect(RedirectGuard.isSameOrigin(try #require(URL(string: "https://SYNC.example:8443/other")), as: base), "case of the host aside")
        #expect(!RedirectGuard.isSameOrigin(try #require(URL(string: "https://evil.example:8443/maer/v2/key")), as: base))
        #expect(!RedirectGuard.isSameOrigin(try #require(URL(string: "http://sync.example:8443/maer/v2/key")), as: base), "never from https to http")
        #expect(!RedirectGuard.isSameOrigin(try #require(URL(string: "https://sync.example/maer/v2/key")), as: base), "another port")
    }

    @Test("a pin read as unreadable stays unreadable; only a missing pin is no pin")
    func pinReading() {
        #expect(ServiceKeyPin.reading(.value("ab:cd")) == .held("ab:cd"))
        #expect(ServiceKeyPin.reading(.value("")) == ServiceKeyPin.PinRead.none)
        #expect(ServiceKeyPin.reading(.missing) == ServiceKeyPin.PinRead.none)
        #expect(ServiceKeyPin.reading(.unreadable) == .unreadable)
        #expect(ServiceKeyPin.reading(.undecodable) == .damaged, "there but not readable is not gone, and is told apart")
    }

    /// The door with the wires the app gives it, against two real servers.
    @Test("the key's question of the door and the handshake of its tunnel reach no other server by a redirect", .ownStores)
    func theQuestionStaysAtItsOrigin() async throws {
        let foreign = try await LoopbackServer.start { _ in
            .answer(.json("{\"key\": \"\(Data(repeating: 7, count: 32).base64EncodedString())\"}"))
        }
        defer { foreign.stop() }
        let elsewhere = foreign.url("/v2/key").absoluteString
        let typed = try await LoopbackServer.start { _ in .answer(.redirect(to: elsewhere)) }
        defer { typed.stop() }
        let door = MaerSyncHTTP()

        await #expect(throws: (any Error).self) { try await door.serviceKey(at: typed.url()) }
        #expect(typed.requests.count == 1, "the precondition: the typed address was asked")
        await #expect(throws: (any Error).self) {
            _ = try await door.fetch(kind: "stands", scope: "", access: MaerSyncAccess(baseURL: typed.url(), token: "a-token"))
        }
        #expect(typed.requests.count == 2, "the precondition: the tunnel asked for the key")
        #expect(foreign.requests.isEmpty, "the question went to \(foreign.requests.map(\.target)) of another server")
        #expect(ServiceKeyPin.read(for: typed.url()) == ServiceKeyPin.PinRead.none, "another server's key was held for the typed address")
    }

    @Test("a held key that cannot be read now stops a sign-in and a handshake: the offered key is not held over it, nothing of the password is asked",
          .ownStores)
    func anUnreadablePinStops() async throws {
        let own = try #require(OwnStores.current)
        let base = try #require(URL(string: "https://sync.example.test"))
        #expect(ServiceKeyPin.hold("AAAA-BBBB", for: base))
        own.keychain.lock()

        let transport = MaerSyncCarrierTests.FakeTransport()
        let outcome = await MaerSyncSignIn.perform(address: base.absoluteString, owner: "owner-a", password: "a password",
                                                   device: "dev-a", transport: transport)
        #expect(outcome == .keyPinUnreadable)
        #expect(transport.keyRequests == 1 && transport.saltRequests == 0 && transport.tokenRequests == 0)

        let service = MaerSyncTunnelTests.FakeService()
        await #expect(throws: MaerSyncFailure.unreadable) {
            _ = try await MaerSyncTunnel.handshake(at: base) { request in try await service.answer(request) }
        }
        #expect(await service.handshakes == 0, "a handshake went out against a key nobody could compare")

        own.keychain.lock(false)
        #expect(ServiceKeyPin.read(for: base) == .held("AAAA-BBBB"), "the held key was written over")
    }
}
#endif
