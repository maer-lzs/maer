// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import CryptoKit
import Foundation
@testable import Maer

/// The fence on the contract, app side.
///
/// The service has lived in a repo of its own since the move. `CONTRACT.md`
/// lies in both, byte for byte the same, and each side holds it against
/// its OWN code. **No fence sees the other repo**, and the contract says so
/// instead of keeping quiet about it: what the two fences achieve
/// is that a change to the wire that touches only one side turns red there on the
/// next run, instead of staying silent until a device stops
/// agreeing.
struct SyncContractFenceTests {
    /// The machine-readable block, name to values.
    nonisolated static func declared(in text: String) -> [String: [String]] {
        guard let start = text.range(of: "<!-- maer-sync-contract"),
              let end = text.range(of: "-->", range: start.upperBound..<text.endIndex)
        else { return [:] }
        var out: [String: [String]] = [:]
        for line in text[start.upperBound..<end.lowerBound].split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            out[parts[0].trimmingCharacters(in: .whitespaces)] =
                parts[1].split(separator: " ").map(String.init)
        }
        return out
    }

    /// Not `nonisolated`: the file enumeration of the project fence is bound to
    /// the main actor, and the language mode does not allow a call from
    /// outside. The two helpers above do not need it.
    @MainActor
    static func sources() throws -> String {
        try ProjectFileIntegrityTests.sourceFiles()
            .map { try SourceTree.text($0) }
            .joined(separator: "\n")
    }

    /// Answers that are handled BY NAME, each with its reason.
    nonisolated static let byName: [String: String] = [
        "200": "die einzige gelungene",
        "401": "haelt die Runden an, bis sich jemand neu anmeldet",
        "404": "kein solches Dokument, eine gewoehnliche Antwort",
        "409": "der Schrieb schrumpfte ohne Ansage, mit eigenem Satz",
        "412": "die Fassung hat sich bewegt, also neu lesen und wiederholen",
        "503": "der Dienst hat noch keine Kennung, und das kann ein Mensch beenden",
        "410": "die Sitzung ist beendet; ein Handschlag und eine Wiederholung, kein Satz an einen Menschen",
        "403": "steht mit Absicht NICHT im Vertrag: er kommt von etwas davor",
        "428": "das Passwort setzte der Betreiber; die Anmeldung fragt nach einem neuen, nichts reist",
        "429": "zu viele Fehlversuche; die Seite sagt mit Retry-After, wann, und nichts wiederholt sich selbst",
    ]

    /// The same for the published vectors, which also lie twice.
    /// They are foreign numbers, copied word for word, so a
    /// difference between the copies would mean that one of the two is no longer
    /// a copy.
    nonisolated static let vectorsDigest =
        "f33e06a31acb005ff39acea462a19fe02f3354a6da113abfa6febadd13d6f196"

    nonisolated static func digest(ofFileAt url: URL) throws -> String {
        try Data(contentsOf: url).sha256Hexed
    }

    /// Every request that leaves the device, and what the service answered.
    private actor Outside {
        let service = MaerSyncTunnelTests.FakeService()
        private(set) var tokens: [String] = []

        func answer(_ request: URLRequest) async throws -> (Data, HTTPURLResponse?) {
            if let token = request.value(forHTTPHeaderField: "Authorization") { tokens.append("\(request.url?.path ?? "") \(token)") }
            return try await service.answer(request)
        }
    }

    /// The sign-in, the salt and the change of a password come before a
    /// token and carry none; the four other ways carry it. Nothing outside
    /// the sealed session shows it: not the key, not the handshake, not the
    /// question about reach, not the sealed requests.
    @Test("the token travels only inside the sealed session, on the four ways that have one", .ownStores)
    @MainActor
    func theTokenTravelsOnlySealed() async throws {
        let outside = Outside()
        await outside.service.set { method, target, _ in
            if target == "/v1/token" || target == "/v1/password" { return (200, [:], Data(#"{"token": "t-9"}"#.utf8)) }
            if target.hasPrefix("/v1/salt") {
                return (200, [:], Data(#"{"salt": "c2FsdA==", "kdf": "pbkdf2-hmac-sha256", "rounds": 1000, "form": "proof"}"#.utf8))
            }
            if target.hasPrefix("/v1/docs/") { return (200, [:], Data(#"{"documents": []}"#.utf8)) }
            if target.hasPrefix("/v1/katalog/") { return (304, [:], Data()) }
            return (200, method == "PUT" ? ["ETag": "5"] : ["ETag": "4", "X-Maer-Format": "1"], Data("{}".utf8))
        }
        let door = MaerSyncHTTP(tunnels: MaerSyncTunnels { try await outside.answer($0) }) { try await outside.answer($0) }
        let base = try #require(URL(string: "https://\(UUID().uuidString.lowercased()).test"))
        let access = MaerSyncAccess(baseURL: base, token: "t-9")

        _ = try await door.serviceKey(at: base)
        _ = try await door.health(at: base)
        _ = try await door.salt(owner: "owner-a", at: base)
        _ = try await door.token(owner: "owner-a", proof: "cHJvb2Y=", device: "d", at: base)
        _ = try await door.changePassword(owner: "owner-a", device: "d", current: .proof("cHJvb2Y="),
                                          new: MaerSyncNewPassword(proof: "bmV3", salt: Data("salt".utf8), rounds: 1000), at: base)
        _ = try await door.fetch(kind: "stands", scope: "", access: access)
        _ = try await door.write(kind: "stands", scope: "", body: Data("{}".utf8), format: 1, ifMatch: "4",
                                 declaredShrink: false, access: access)
        _ = try await door.list(kind: "claim", access: access)
        _ = try await door.catalog(MaerSyncCatalogQuery(source: "s", after: nil, count: 1, since: nil, ifNoneMatch: nil), access: access)

        let targets = await outside.service.innerTargets
        let tokens = await outside.service.innerHeaders.map { $0["Authorization"] ?? "none" }
        let sent = zip(targets, tokens).map { "\($0.prefix { $0 != "?" }): \($1)" }
        #expect(sent == ["GET /v1/salt: none", "POST /v1/token: none", "POST /v1/password: none",
                         "GET /v1/doc/stands: Bearer t-9", "PUT /v1/doc/stands: Bearer t-9",
                         "GET /v1/docs/claim: Bearer t-9", "GET /v1/katalog/s: Bearer t-9"])
        #expect(await outside.tokens == [], "a token lies on a request in the clear")
    }

    /// The upgrade of the socket is the one request of that way that is not
    /// sealed: it names its session and no token.
    @Test("the upgrade of the changes socket names its session and no token", .ownStores)
    @MainActor
    func theSocketUpgradeCarriesNoToken() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        defer { server.stop() }
        let outside = Outside()
        let socket = MaerSyncSocket { try await outside.answer($0) }
        defer { socket.close() }
        _ = await withCheckedContinuation { (ended: CheckedContinuation<Bool, Never>) in
            socket.open(access: MaerSyncAccess(baseURL: server.url(), token: "t-9"),
                        onAnnouncement: { _ in }, onClose: { ended.resume(returning: $0) })
        }
        let upgrade = try #require(server.requests.first)
        #expect(upgrade.path == "/v1/changes")
        #expect(upgrade.values("X-Maer-Session").count == 1)
        #expect(upgrade.values("Authorization") == [])
        #expect(await outside.tokens == [], "a token lies on the handshake")
    }

    @Test("the two session paths build their address through the one door")
    func theTwoSessionWaysBuildTheirAddressThroughTheOneDoor() {
        let base = URL(string: "https://sync.example.com")!
        #expect(MaerSyncPaths.key(base).absoluteString == "https://sync.example.com/v2/key")
        #expect(MaerSyncPaths.session(base).absoluteString == "https://sync.example.com/v1/session")
    }

}

nonisolated extension Data {
    /// The imprint as hex, without CryptoKit in a fence file: the fences
    /// also run where nobody expects a framework, and SHA-256
    /// is already available here as a tool anyway.
    var sha256Hexed: String {
        Data(SHA256.hash(data: self)).map { String(format: "%02x", $0) }.joined()
    }
}
#endif
