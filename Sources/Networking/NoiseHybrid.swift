// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import CryptoKit
import Foundation

/// The hybrid session of the sync service (contract addition session-pq-1):
/// Noise `NK` with the KEM tokens of the Noise HFS draft, so a recording of
/// today's traffic stays closed as long as X25519 or ML-KEM-768 holds.
///
///     Noise_NKhfs_25519+MLKEM768_ChaChaPoly_SHA256
///     <- s
///     ...
///     -> e, es, e1
///     <- e, ee, ekem1
nonisolated enum NoiseNKHFS {
    /// 44 bytes, so the initial hash is its hash, not the name padded.
    static let protocolName = Data("Noise_NKhfs_25519+MLKEM768_ChaChaPoly_SHA256".utf8)
    static let kemPublicLength = 1184
    static let kemCiphertextLength = 1088

    /// The device's message: its ephemeral key, the sealed KEM public key,
    /// the sealed payload.
    static func firstMessageLength(payload: Int) -> Int {
        NoiseNK.keyLength + kemPublicLength + NoiseNK.tagLength + payload + NoiseNK.tagLength
    }

    /// The service's reply: its ephemeral key, the sealed KEM ciphertext,
    /// the sealed payload.
    static func replyLength(payload: Int) -> Int {
        NoiseNK.keyLength + kemCiphertextLength + NoiseNK.tagLength + payload + NoiseNK.tagLength
    }
}

/// Where a hybrid handshake stands. A class of its own, holding nothing of a
/// newer system: listing every class realizes it on every system.
nonisolated final class NoiseHybridProgress {
    var symmetric = NoiseSymmetricState(protocolName: NoiseNKHFS.protocolName)
    /// Two messages, one turn each: the device writes the first and reads
    /// the second; anything else out of turn throws.
    var messagesDone = 0
}

/// The device's half of the hybrid handshake. The device never encapsulates,
/// so the service's half is not here. A struct, because it holds an ML-KEM
/// key: a class would be realized below iOS 26 too, where that key has no
/// metadata.
@available(iOS 26.0, macOS 26.0, *)
nonisolated struct NoiseHybridInitiator {
    private let progress = NoiseHybridProgress()
    private var symmetric: NoiseSymmetricState {
        get { progress.symmetric }
        nonmutating set { progress.symmetric = newValue }
    }
    private var messagesDone: Int {
        get { progress.messagesDone }
        nonmutating set { progress.messagesDone = newValue }
    }
    private let remoteStatic: Data
    private let ephemeral: Curve25519.KeyAgreement.PrivateKey
    private let kem: MLKEM768.PrivateKey

    var handshakeHash: Data { symmetric.h }
    /// The KEM public key this handshake sends.
    var kemPublicKey: Data { kem.publicKey.rawRepresentation }

    /// `ephemeralPrivate` and `kemSeed` (the 64 bytes `d || z` of FIPS 203)
    /// are injectable ONLY so the vectors can be replayed.
    init(remoteStatic: Data,
         ephemeralPrivate: Curve25519.KeyAgreement.PrivateKey? = nil,
         kemSeed: Data? = nil) throws {
        self.remoteStatic = remoteStatic
        ephemeral = ephemeralPrivate ?? Curve25519.KeyAgreement.PrivateKey()
        kem = try kemSeed.map { try MLKEM768.PrivateKey(seedRepresentation: $0, publicKey: nil) } ?? MLKEM768.PrivateKey()
        // Empty prologue, then the pre-message of NK: the service's static key.
        symmetric.mixHash(Data())
        symmetric.mixHash(remoteStatic)
    }

    /// `-> e, es, e1` and the payload.
    func writeMessage(_ payload: Data = Data()) throws -> Data {
        guard messagesDone == 0 else { throw NoiseFailure.outOfStep }
        let ePublic = ephemeral.publicKey.rawRepresentation
        symmetric.mixHash(ePublic)
        symmetric.mixKey(try NoiseNK.agree(private: ephemeral, publicKey: remoteStatic))
        let sealedKEM = try symmetric.encryptAndHash(kemPublicKey)
        let message = ePublic + sealedKEM + (try symmetric.encryptAndHash(payload))
        messagesDone = 1
        return message
    }

    /// `<- e, ee, ekem1` and the payload. Read on a copy: only a reply that
    /// opened becomes the handshake's, so a forgery leaves it where it was.
    func readMessage(_ message: Data) throws -> Data {
        guard messagesDone == 1 else { throw NoiseFailure.outOfStep }
        let sealedLength = NoiseNKHFS.kemCiphertextLength + NoiseNK.tagLength
        guard message.count >= NoiseNK.keyLength + sealedLength + NoiseNK.tagLength else {
            throw NoiseFailure.notAHandshakeMessage
        }
        let remoteEphemeral = Data(message.prefix(NoiseNK.keyLength))
        let trial = symmetric.copy()
        trial.mixHash(remoteEphemeral)
        trial.mixKey(try NoiseNK.agree(private: ephemeral, publicKey: remoteEphemeral))
        let sealedCiphertext = Data(message.dropFirst(NoiseNK.keyLength).prefix(sealedLength))
        // The tag is checked before the decapsulation reads the ciphertext.
        let ciphertext = try trial.decryptAndHash(sealedCiphertext)
        let secret = try kem.decapsulate(ciphertext)
        trial.mixKey(secret.withUnsafeBytes { Data($0) })
        let payload = try trial.decryptAndHash(Data(message.dropFirst(NoiseNK.keyLength + sealedLength)))
        symmetric = trial
        messagesDone = 2
        return payload
    }

    /// The two transport keys: the device sends with the first.
    func split() throws -> (send: NoiseCipherState, receive: NoiseCipherState) {
        guard messagesDone == 2 else { throw NoiseFailure.outOfStep }
        let (first, second) = symmetric.split()
        return (first, second)
    }
}

/// Which handshake the device asks for.
nonisolated enum MaerSyncHandshakeForm: Equatable {
    case hybrid
    case classic

    /// Hybrid only with ML-KEM, and while the service did not answer the
    /// hybrid path with 404 in this start; otherwise `/v1`.
    static func choose(canKEM: Bool, hybridAbsent: Bool) -> MaerSyncHandshakeForm {
        canKEM && !hybridAbsent ? .hybrid : .classic
    }

    /// Whether this system has ML-KEM-768: iOS 26 and newer.
    static var deviceCanKEM: Bool {
        if #available(iOS 26.0, macOS 26.0, *) { return true }
        return false
    }
}
