// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import CryptoKit
import Foundation
@testable import Maer

/// The device's half of the hybrid handshake held against the service's
/// vectors (contract addition session-pq-1).
///
/// The vectors are the service's file, copied byte for byte with its
/// provenance (`Fixtures/Noise/noise-nkhfs.json`). They were made by two
/// independent ML-KEM implementations on top of a Noise construction that
/// first reproduced both published NK vectors, and their X25519 keys are the
/// published ones. A device never encapsulates, so it checks the bytes it
/// writes and the reply it reads.
///
/// ML-KEM-768 is in CryptoKit from iOS 26; on an older system the cases that
/// need it are skipped by their availability, and the device speaks `/v1`.
struct NoiseHybridTests {
    nonisolated struct Vector: Decodable {
        let protocol_name: String
        let prologue: String
        let init_ephemeral: String
        let init_kem_seed: String
        let resp_static_public: String
        let init_kem_public: String
        let handshake_hash: String
        let messages: [NoiseNKTests.Vector.Message]
    }

    nonisolated struct Refusal: Decodable {
        let vector: Int
        let message: Int
        let flip_byte_at: Int
    }

    nonisolated struct Vectors: Decodable {
        let refusals: [Refusal]
        let vectors: [Vector]
    }

    nonisolated static func fixture() throws -> Vectors {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Noise/noise-nkhfs.json")
        return try JSONDecoder().decode(Vectors.self, from: try Data(contentsOf: url))
    }

    static func bytes(_ hex: String) -> Data { NoiseNKTests.bytes(hex) }

    @available(iOS 26.0, macOS 26.0, *)
    static func initiator(_ vector: Vector) throws -> NoiseHybridInitiator {
        try NoiseHybridInitiator(remoteStatic: bytes(vector.resp_static_public),
                                 ephemeralPrivate: try NoiseNKTests.key(vector.init_ephemeral),
                                 kemSeed: bytes(vector.init_kem_seed))
    }

    @available(iOS 26.0, macOS 26.0, *)
    @Test("both vectors come out byte for byte: the KEM key from its seed, the device's message, the reply, the hash, the transport", .needsTheTests)
    func bothVectorsByteForByte() throws {
        let vectors = try Self.fixture().vectors
        try #require(vectors.count == 2)
        for (index, vector) in vectors.enumerated() {
            #expect(vector.protocol_name == String(decoding: NoiseNKHFS.protocolName, as: UTF8.self))
            let device = try Self.initiator(vector)
            #expect(device.kemPublicKey == Self.bytes(vector.init_kem_public), "vector \(index): the KEM key of the seed")
            let first = try device.writeMessage(Self.bytes(vector.messages[0].payload))
            #expect(first == Self.bytes(vector.messages[0].ciphertext), "vector \(index): the device's message")
            let payload = try device.readMessage(Self.bytes(vector.messages[1].ciphertext))
            #expect(payload == Self.bytes(vector.messages[1].payload), "vector \(index): the reply's payload")
            #expect(device.handshakeHash == Self.bytes(vector.handshake_hash), "vector \(index): the handshake hash")
            let keys = try device.split()
            #expect(try keys.send.encrypt(ad: Data(), plaintext: Self.bytes(vector.messages[2].payload))
                    == Self.bytes(vector.messages[2].ciphertext), "vector \(index): the first transport message")
            #expect(try keys.receive.decrypt(ad: Data(), ciphertext: Self.bytes(vector.messages[3].ciphertext))
                    == Self.bytes(vector.messages[3].payload), "vector \(index): the service's transport message")
        }
    }

    @available(iOS 26.0, macOS 26.0, *)
    @Test("a changed KEM ciphertext fails on its tag, the handshake stays, and the true reply still opens", .needsTheTests)
    func aChangedCapsuleFailsOnItsTag() throws {
        let fixture = try Self.fixture()
        let refusal = try #require(fixture.refusals.first { $0.message == 1 })
        let vector = fixture.vectors[refusal.vector]
        let device = try Self.initiator(vector)
        _ = try device.writeMessage(Self.bytes(vector.messages[0].payload))
        var forged = Self.bytes(vector.messages[1].ciphertext)
        forged[forged.startIndex + refusal.flip_byte_at] ^= 0x01
        #expect(throws: (any Error).self, "a changed ciphertext was read") { try device.readMessage(forged) }
        #expect(try device.readMessage(Self.bytes(vector.messages[1].ciphertext)) == Self.bytes(vector.messages[1].payload),
                "the forgery moved the handshake on")
        #expect(device.handshakeHash == Self.bytes(vector.handshake_hash))
    }

    @Test("the lengths: the device's message is 1248 + n bytes, the reply 1152 + n, measured at both vectors", .needsTheTests)
    func theLengthsOfTheContract() throws {
        #expect(NoiseNKHFS.firstMessageLength(payload: 0) == 1248)
        #expect(NoiseNKHFS.replyLength(payload: 0) == 1152)
        for vector in try Self.fixture().vectors {
            let messages = vector.messages
            #expect(Self.bytes(messages[0].ciphertext).count
                    == NoiseNKHFS.firstMessageLength(payload: Self.bytes(messages[0].payload).count))
            #expect(Self.bytes(messages[1].ciphertext).count
                    == NoiseNKHFS.replyLength(payload: Self.bytes(messages[1].payload).count))
        }
    }

    @Test("the form: hybrid with ML-KEM while the service did not say 404 in this start, else /v1")
    func theFormOfTheHandshake() {
        #expect(MaerSyncHandshakeForm.choose(canKEM: true, hybridAbsent: false) == .hybrid)
        #expect(MaerSyncHandshakeForm.choose(canKEM: true, hybridAbsent: true) == .classic)
        #expect(MaerSyncHandshakeForm.choose(canKEM: false, hybridAbsent: false) == .classic)
        #expect(MaerSyncHandshakeForm.choose(canKEM: false, hybridAbsent: true) == .classic)
        if #available(iOS 26.0, macOS 26.0, *) {
            #expect(MaerSyncHandshakeForm.deviceCanKEM)
        } else {
            #expect(!MaerSyncHandshakeForm.deviceCanKEM, "a system without ML-KEM counts as one with it")
        }
    }

    @Test("Fence: each handshake is begun in one place, the tunnel's, and each protocol is named once", .needsTheSources)
    func oneHandshakeSite() throws {
        let files = ProjectFileIntegrityTests.sourceTexts(in: ["Sources"])
        func sites(_ call: String) -> [String] {
            files.flatMap { file in
                Array(repeating: file.name, count: SyncContractFenceTests.stripped(file.text).components(separatedBy: call).count - 1)
            }
        }
        #expect(sites("NoiseHandshake(") == ["MaerSyncTunnel.swift"], "\(sites("NoiseHandshake("))")
        #expect(sites("NoiseHybridInitiator(") == ["MaerSyncTunnel.swift"], "\(sites("NoiseHybridInitiator("))")
        #expect(sites("\"Noise_NK_25519_ChaChaPoly_SHA256\"").count == 1)
        #expect(sites("\"Noise_NKhfs_25519+MLKEM768_ChaChaPoly_SHA256\"").count == 1)
    }
}

/// A class is an Objective-C class on Apple systems, and listing every class
/// (XCTest at its start, crash and analytics libraries) realizes it on every
/// system. A class that holds a type of a newer system than the floor then
/// has no metadata for it below that system and crashes there. Such a type
/// lives in a struct; a struct is in no class list.
struct NewerSystemClassFenceTests {
    /// The lowest iOS the app runs on.
    static let floor = 18

    /// The lines of `text` that declare a class or an actor right under an
    /// iOS availability above `floor`.
    static func classesOfANewerSystem(in text: String, floor: Int) -> [Int] {
        let lines = text.components(separatedBy: "\n")
        var found: [Int] = []
        for (index, line) in lines.enumerated() {
            guard let range = line.range(of: "@available(iOS "),
                  let major = Int(line[range.upperBound...].prefix { $0.isNumber }),
                  major > floor else { continue }
            var next = index + 1
            while next < lines.count, lines[next].trimmingCharacters(in: .whitespaces).hasPrefix("@") { next += 1 }
            guard next < lines.count else { continue }
            let words = lines[next].split(separator: " ").map(String.init)
            if words.contains("class") || words.contains("actor") { found.append(next + 1) }
        }
        return found
    }

    @Test("the probe: a class under a newer system is caught, a struct is not")
    func theProbeTears() {
        let planted = "@available(iOS 26.0, macOS 26.0, *)\nnonisolated final class Planted {\n}\n"
        #expect(Self.classesOfANewerSystem(in: planted, floor: Self.floor) == [2])
        let behindAnAttribute = "@available(iOS 26.0, *)\n@MainActor\nactor Planted {}\n"
        #expect(Self.classesOfANewerSystem(in: behindAnAttribute, floor: Self.floor) == [3])
        let aStruct = "@available(iOS 26.0, *)\nnonisolated struct Planted {}\n"
        #expect(Self.classesOfANewerSystem(in: aStruct, floor: Self.floor).isEmpty)
        let theFloor = "@available(iOS 18.0, *)\nfinal class Planted {}\n"
        #expect(Self.classesOfANewerSystem(in: theFloor, floor: Self.floor).isEmpty)
    }

    @Test("no class and no actor of the app holds a type of a newer system", .needsTheSources)
    func noClassCarriesATypeOfANewerSystem() throws {
        var found: [String] = []
        for file in ProjectFileIntegrityTests.sourceFiles() {
            for line in Self.classesOfANewerSystem(in: try SourceTree.text(file), floor: Self.floor) {
                found.append("\(file.lastPathComponent):\(line)")
            }
        }
        #expect(found == [])
        // The floor is the project's own: every iOS target of the project.
        let project = try SourceTree.text(SourceTree.root.appendingPathComponent("Maer.xcodeproj/project.pbxproj"))
        let targets = Set(project.components(separatedBy: "\n")
            .filter { $0.contains("IPHONEOS_DEPLOYMENT_TARGET = ") }
            .map { $0.trimmingCharacters(in: .whitespaces) })
        #expect(targets == ["IPHONEOS_DEPLOYMENT_TARGET = \(Self.floor).0;"])
    }

    /// The trait of a case that runs only where the device has no ML-KEM.
    static let belowTheKEMSystem = ".enabled(if: !MaerSyncHandshakeForm.deviceCanKEM)"

    /// The `@Test` lines of `text` whose case tells the tunnel it can
    /// encapsulate without saying for which system: neither an iOS 26
    /// availability above it nor the trait `belowTheKEMSystem` on it. Such a
    /// case expects the hybrid path, and below iOS 26 the tunnel never takes it.
    /// Asking the pure rule `MaerSyncHandshakeForm.choose` holds on every
    /// system and is no claim.
    static func testsClaimingKEMWithoutTheirSystem(in text: String) -> [Int] {
        let claim = "canKEM: " + "true"
        let lines = text.components(separatedBy: "\n")
        var found: [Int] = []
        for (index, line) in lines.enumerated() where line.contains("@Test(") {
            var attributes = line
            var above = index - 1
            while above >= 0, lines[above].trimmingCharacters(in: .whitespaces).hasPrefix("@") {
                attributes += "\n" + lines[above]
                above -= 1
            }
            var end = index + 1
            while end < lines.count, !lines[end].contains("@Test(") { end += 1 }
            let claims = lines[(index + 1)..<end].filter { $0.contains(claim) && !$0.contains("HandshakeForm.choose(") }
            guard !claims.isEmpty else { continue }
            if attributes.contains("@available(iOS 26") || attributes.contains(belowTheKEMSystem) { continue }
            found.append(index + 1)
        }
        return found
    }

    @Test("the probe: a case that claims the KEM without its system is caught")
    func theKEMProbeTears() {
        let claim = "canKEM: " + "true"
        let bare = "    @Test(\"x\")\n    func x() {\n        go(\(claim))\n    }\n"
        #expect(Self.testsClaimingKEMWithoutTheirSystem(in: bare) == [1])
        let marked = "    @available(iOS 26.0, macOS 26.0, *)\n" + bare
        #expect(Self.testsClaimingKEMWithoutTheirSystem(in: marked).isEmpty)
        let below = "    @Test(\"x\", \(Self.belowTheKEMSystem))\n    func x() {\n        go(\(claim))\n    }\n"
        #expect(Self.testsClaimingKEMWithoutTheirSystem(in: below).isEmpty)
        let without = "    @Test(\"x\")\n    func x() {\n        go(canKEM: false)\n    }\n"
        #expect(Self.testsClaimingKEMWithoutTheirSystem(in: without).isEmpty)
        let theRule = "    @Test(\"x\")\n    func x() {\n        MaerSyncHandshakeForm.choose(\(claim), hybridAbsent: false)\n    }\n"
        #expect(Self.testsClaimingKEMWithoutTheirSystem(in: theRule).isEmpty)
    }

    @Test("every case that tells the tunnel it can encapsulate names its system", .needsTheSources)
    func everyKEMCaseNamesItsSystem() throws {
        var found: [String] = []
        let tests = SourceTree.files(under: SourceTree.root.appendingPathComponent("MaerTests"))
            .filter { $0.pathExtension == "swift" }
        for file in tests {
            for line in Self.testsClaimingKEMWithoutTheirSystem(in: try SourceTree.text(file)) {
                found.append("\(file.lastPathComponent):\(line)")
            }
        }
        #expect(found == [])
    }
}
#endif
