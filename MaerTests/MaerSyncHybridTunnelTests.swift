// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import CryptoKit
import Foundation
@testable import Maer

/// The tunnel's choice between the hybrid handshake (`/v2/session`) and the
/// classic one (`/v1/session`), against a service stood in by real Noise
/// responders: the hybrid one only in this test target, because the app
/// never encapsulates.
@MainActor
@Suite(.ownStores)
struct MaerSyncHybridTunnelTests {
    /// How the stand-in answers the hybrid path.
    enum HybridPath: Sendable { case carried, refused, answers(Int) }

    actor HybridService {
        let key = Curve25519.KeyAgreement.PrivateKey()
        let hybridPath: HybridPath
        private var sessions: [String: (send: NoiseCipherState, receive: NoiseCipherState)] = [:]
        /// Every path asked in the clear, in order.
        var plainPaths: [String] = []
        var sealedRequests = 0
        /// Every request in the clear that carried an access.
        var plainWithAccess: [String] = []
        /// The outer answer to a sealed request, in the place of the service's.
        private let sealedStatus: Int?

        init(hybridPath: HybridPath, sealedStatus: Int? = nil) {
            self.hybridPath = hybridPath
            self.sealedStatus = sealedStatus
        }

        var fingerprint: String { ServiceKeyFingerprint.written(for: key.publicKey.rawRepresentation)! }

        private func response(_ status: Int, _ url: URL, headers: [String: String] = [:]) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        }

        private func newName(_ keys: (send: NoiseCipherState, receive: NoiseCipherState)) -> String {
            let name = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            sessions[name] = keys
            return name
        }

        func answer(_ request: URLRequest) throws -> (Data, HTTPURLResponse?) {
            let url = request.url!
            let named = request.value(forHTTPHeaderField: "X-Maer-Session")
            if named == nil { plainPaths.append(url.path) }
            if request.value(forHTTPHeaderField: "Authorization") != nil { plainWithAccess.append(url.path) }
            if url.path.hasSuffix("/v2/key") {
                let body = try JSONSerialization.data(withJSONObject: [
                    "key": key.publicKey.rawRepresentation.base64EncodedString(), "fingerprint": fingerprint])
                return (body, response(200, url, headers: ["X-Maer-Contract": "6"]))
            }
            if let named {
                // One door for names of either handshake, on either path.
                sealedRequests += 1
                if let sealedStatus { return (Data(), response(sealedStatus, url)) }
                guard let keys = sessions[named],
                      let opened = try? keys.receive.decrypt(ad: Data(), ciphertext: request.httpBody ?? Data()),
                      (try? MaerSyncFrame.unpack(opened)) != nil
                else { return (Data(), response(400, url)) }
                let frame = try MaerSyncFrame.pack(head: ["status": 200, "headers": [:]], body: Data("{}".utf8))
                return (try keys.send.encrypt(ad: Data(), plaintext: frame), response(200, url))
            }
            if url.path.hasSuffix("/v2/session") {
                switch hybridPath {
                case .answers(let status): return (Data("{\"reason\": \"not here\"}".utf8), response(status, url))
                case .refused: return (Data("{\"reason\": \"not a handshake\"}".utf8), response(400, url))
                case .carried:
                    guard #available(iOS 26.0, macOS 26.0, *) else { return (Data(), response(404, url)) }
                    let (reply, keys) = try Self.hybridRespond(to: request.httpBody ?? Data(), staticKey: key)
                    return (reply, response(200, url, headers: ["X-Maer-Session": newName(keys)]))
                }
            }
            if url.path.hasSuffix("/v1/session") {
                let responder = NoiseHandshake(initiator: false, staticPrivate: key)
                _ = try responder.readMessage(request.httpBody ?? Data())
                let reply = try responder.writeMessage()
                let split = try responder.split()
                return (reply, response(200, url, headers: ["X-Maer-Session": newName((split.send, split.receive))]))
            }
            return (Data(), response(404, url))
        }

        /// The service's half of `Noise_NKhfs_25519+MLKEM768`, for the
        /// stand-in only: read `e, es, e1`, answer `e, ee, ekem1`.
        @available(iOS 26.0, macOS 26.0, *)
        static func hybridRespond(to message: Data, staticKey: Curve25519.KeyAgreement.PrivateKey) throws
            -> (Data, (send: NoiseCipherState, receive: NoiseCipherState)) {
            let state = NoiseSymmetricState(protocolName: NoiseNKHFS.protocolName)
            state.mixHash(Data())
            state.mixHash(staticKey.publicKey.rawRepresentation)
            let remoteEphemeral = Data(message.prefix(32))
            state.mixHash(remoteEphemeral)
            state.mixKey(try NoiseNK.agree(private: staticKey, publicKey: remoteEphemeral))
            let sealedKEM = Data(message.dropFirst(32).prefix(NoiseNKHFS.kemPublicLength + NoiseNK.tagLength))
            let kemPublic = try MLKEM768.PublicKey(rawRepresentation: try state.decryptAndHash(sealedKEM))
            _ = try state.decryptAndHash(Data(message.dropFirst(32 + NoiseNKHFS.kemPublicLength + NoiseNK.tagLength)))
            let ephemeral = Curve25519.KeyAgreement.PrivateKey()
            state.mixHash(ephemeral.publicKey.rawRepresentation)
            state.mixKey(try NoiseNK.agree(private: ephemeral, publicKey: remoteEphemeral))
            let encapsulation = try kemPublic.encapsulate()
            let sealedCiphertext = try state.encryptAndHash(encapsulation.encapsulated)
            state.mixKey(encapsulation.sharedSecret.withUnsafeBytes { Data($0) })
            let reply = ephemeral.publicKey.rawRepresentation + sealedCiphertext + (try state.encryptAndHash(Data()))
            let (first, second) = state.split()
            return (reply, (send: second, receive: first))
        }
    }

    private func host() -> URL { URL(string: "https://\(UUID().uuidString.lowercased()).test")! }

    private func exchangeOnce(_ service: HybridService, at base: URL, canKEM: Bool) async throws -> MaerSyncTunnel {
        let tunnel = MaerSyncTunnel(base: base, wire: { request in try await service.answer(request) }, canKEM: canKEM)
        let reply = try await tunnel.exchange(method: "GET", target: "/v1/doc/stands?scope=", headers: [:], body: Data())
        #expect(reply.status == 200)
        return tunnel
    }

    @available(iOS 26.0, macOS 26.0, *)
    @Test("a service with the addition gets the hybrid handshake, not the classic one, and a request goes through it")
    func aHybridServiceGetsTheHybridHandshake() async throws {
        let base = host()
        let service = HybridService(hybridPath: .carried)
        _ = try await exchangeOnce(service, at: base, canKEM: true)
        let asked = await service.plainPaths
        #expect(asked.contains { $0.hasSuffix("/v2/session") }, "the hybrid path was not asked: \(asked)")
        #expect(!asked.contains { $0.hasSuffix("/v1/session") }, "the classic handshake was asked: \(asked)")
        #expect(await service.sealedRequests == 1)
    }

    @available(iOS 26.0, macOS 26.0, *)
    @Test("a service without the addition: 404, or 401 and 426 of an older one, at /v2, the same handshake goes to /v1, and the next one asks /v1 at once",
          arguments: [404, 401, 426])
    func aServiceWithoutTheAdditionFallsBackOnce(status: Int) async throws {
        let base = host()
        let service = HybridService(hybridPath: .answers(status))
        let start = Date()
        let tunnel = MaerSyncTunnel(base: base, wire: { request in try await service.answer(request) }, canKEM: true)
        _ = try await tunnel.exchange(method: "GET", target: "/v1/doc/stands?scope=", headers: [:], body: Data())
        let first = await service.plainPaths.filter { $0.hasSuffix("/session") }
        #expect(first.map { String($0.suffix(11)) } == ["/v2/session", "/v1/session"], "the first handshake: \(first)")
        #expect(await service.plainWithAccess.isEmpty, "a request outside the session carries an access")
        // A second tunnel to the same service in the same start: the answer
        // is known, the hybrid path is not asked again.
        _ = try await exchangeOnce(service, at: base, canKEM: true)
        let all = await service.plainPaths.filter { $0.hasSuffix("/session") }
        #expect(all.filter { $0.hasSuffix("/v2/session") }.count == 1, "the hybrid path was asked again: \(all)")
        // The host is this case's alone, so the line is its own.
        let lines = try AppLogLines.library(since: start, prefix: "MAERSYNC the service at ").filter { $0.contains(base.host() ?? "-") }
        #expect(lines.count == 1, "the fallback is said once per service and start: \(lines)")
        #expect(lines.first?.contains("does not carry the hybrid session") == true, "\(lines)")
    }

    @available(iOS 26.0, macOS 26.0, *)
    @Test("another refusal at /v2 does not fall back: it throws, and /v1 is not asked")
    func anotherRefusalAtV2DoesNotFallBack() async throws {
        let base = host()
        let service = HybridService(hybridPath: .refused)
        let tunnel = MaerSyncTunnel(base: base, wire: { request in try await service.answer(request) }, canKEM: true)
        await #expect(throws: (any Error).self) {
            _ = try await tunnel.exchange(method: "GET", target: "/v1/doc/stands?scope=", headers: [:], body: Data())
        }
        let asked = await service.plainPaths.filter { $0.hasSuffix("/session") }
        #expect(asked.map { String($0.suffix(11)) } == ["/v2/session"], "the handshake: \(asked)")
    }

    @available(iOS 26.0, macOS 26.0, *)
    @Test("a service in trouble at /v2 is no older one: 500 and 503 throw, and the next handshake asks /v2 again", arguments: [500, 503])
    func aServiceInTroubleDoesNotFallBack(status: Int) async throws {
        let base = host()
        let service = HybridService(hybridPath: .answers(status))
        for _ in 0..<2 {
            let tunnel = MaerSyncTunnel(base: base, wire: { request in try await service.answer(request) }, canKEM: true)
            await #expect(throws: MaerSyncFailure.status(status)) {
                _ = try await tunnel.exchange(method: "GET", target: "/v1/doc/stands?scope=", headers: [:], body: Data())
            }
        }
        let asked = await service.plainPaths.filter { $0.hasSuffix("/session") }
        #expect(asked.map { String($0.suffix(11)) } == ["/v2/session", "/v2/session"], "the handshake: \(asked)")
    }

    @available(iOS 26.0, macOS 26.0, *)
    @Test("a 401 to a request that carries an access is no older service: it throws, and /v1 is not asked")
    func aRefusedAccessDoesNotFallBack() async throws {
        let base = host()
        let service = HybridService(hybridPath: .carried, sealedStatus: 401)
        let tunnel = MaerSyncTunnel(base: base, wire: { request in try await service.answer(request) }, canKEM: true)
        await #expect(throws: MaerSyncFailure.status(401)) {
            _ = try await tunnel.exchange(method: "GET", target: "/v1/doc/stands?scope=",
                                          headers: ["Authorization": "Bearer a-token"], body: Data())
        }
        let asked = await service.plainPaths.filter { $0.hasSuffix("/session") }
        #expect(asked.map { String($0.suffix(11)) } == ["/v2/session"], "the handshake: \(asked)")
        #expect(await service.sealedRequests == 1)
    }

    @Test("without ML-KEM only /v1 is asked, and that is no fallback")
    func withoutMLKEMOnlyV1() async throws {
        let base = host()
        let service = HybridService(hybridPath: .carried)
        _ = try await exchangeOnce(service, at: base, canKEM: false)
        let asked = await service.plainPaths.filter { $0.hasSuffix("/session") }
        #expect(asked.map { String($0.suffix(11)) } == ["/v1/session"], "the handshake: \(asked)")
    }

    @Test("below iOS 26 a tunnel told it can encapsulate still asks only /v1", .enabled(if: !MaerSyncHandshakeForm.deviceCanKEM, "Requires iOS below 26"))
    func belowIOS26TheTunnelAsksV1() async throws {
        let base = host()
        let service = HybridService(hybridPath: .carried)
        _ = try await exchangeOnce(service, at: base, canKEM: true)
        let asked = await service.plainPaths.filter { $0.hasSuffix("/session") }
        #expect(asked.map { String($0.suffix(11)) } == ["/v1/session"], "the handshake: \(asked)")
    }
}
#endif
