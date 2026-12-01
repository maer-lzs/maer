// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The Mär Sync token and the proofs of a password are held as `Secret`:
/// describing, dumping or reflecting an access, a new password or a
/// current password shows no value. The value comes out only at its door:
/// the `Bearer` header of a request and of the socket, the body of the
/// sign-in and of a password change, and the keychain after a sign-in.
struct MaerSyncSecretTests {
    private let value = "sync-value-7"

    /// Every way a value is turned into text without asking for it.
    private func shown(_ subject: Any) -> [String] {
        var dumped = ""
        dump(subject, to: &dumped)
        let children = Mirror(reflecting: subject).children.map { String(describing: $0.value) }
        return [String(describing: subject), String(reflecting: subject), dumped] + children
    }

    @Test("an access shows its token neither described, nor dumped, nor reflected")
    func anAccessHidesItsToken() throws {
        let access = MaerSyncAccess(baseURL: try #require(URL(string: "https://sync.example.test")), token: "sync-value-7")
        for text in shown(access) { #expect(!text.contains(value), "the token shows: \(text)") }
        #expect(shown(access).contains { $0.contains("sync.example.test") }, "the address still shows")
    }

    @Test("a new password shows its proof neither described, nor dumped, nor reflected")
    func aNewPasswordHidesItsProof() {
        let new = MaerSyncNewPassword(proof: "sync-value-7", salt: Data(repeating: 1, count: 16), rounds: 600_000)
        for text in shown(new) { #expect(!text.contains(value), "the proof shows: \(text)") }
    }

    @Test("the current password as proof shows no value")
    func theCurrentProofIsHidden() {
        for text in shown(MaerSyncCurrent.proof("sync-value-7")) {
            #expect(!text.contains(value), "the proof shows: \(text)")
        }
    }

    @Test("the current password itself, in the move, shows no value")
    func theCurrentSecretIsHidden() {
        for text in shown(MaerSyncCurrent.secret("sync-value-7")) {
            #expect(!text.contains(value), "the password shows: \(text)")
        }
    }

    @Test("the socket's first frame carries the token plainly in its Bearer header")
    func theSocketCarriesTheBearer() throws {
        let base = try #require(URL(string: "https://sync.example.test"))
        let access = MaerSyncAccess(baseURL: base, token: "sync-value-7")
        let url = try #require(MaerSyncPaths.changes(base))
        // The same construction as the first frame of `open(access:)`.
        let frame = try MaerSyncFrame.pack(
            head: MaerSyncFrame.requestHead(method: "GET", target: MaerSyncFrame.target(of: url),
                                            headers: MaerSyncHeaders.authorization(access)),
            body: Data())
        let head = try MaerSyncFrame.unpack(frame).head
        #expect((head["headers"] as? [String: String])?["Authorization"] == "Bearer sync-value-7")
    }

    @Test("the socket builds its first frame from the one header door", .needsTheSources)
    func theSocketUsesTheHeaderDoor() throws {
        let file = try #require(ProjectFileIntegrityTests.sourceFiles().first { $0.lastPathComponent == "MaerSyncClient.swift" })
        let text = try SourceTree.text(file)
        // The last one is the door's; the first is the protocol's.
        let open = try #require(text.range(of: "    func open(access: MaerSyncAccess,", options: .backwards))
        let socket = text[open.lowerBound...].prefix(2_000)
        #expect(socket.contains("headers: MaerSyncHeaders.authorization(access)"), "the socket's header comes from elsewhere")
    }
}
#endif
