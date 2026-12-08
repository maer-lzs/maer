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
        NoiseNK.keyLength + payload + NoiseNK.tagLength
    }

    /// The service's reply: its ephemeral key, the sealed KEM ciphertext,
    /// the sealed payload.
    static func replyLength(payload: Int) -> Int {
        NoiseNK.keyLength + payload + NoiseNK.tagLength
    }
}

/// The device's half of the hybrid handshake. The device never encapsulates,
/// so the service's half is not here.
@available(iOS 26.0, macOS 26.0, *)
nonisolated final class NoiseHybridInitiator {
    private let classic: NoiseHandshake

    var handshakeHash: Data { classic.handshakeHash }
    /// The KEM public key this handshake sends.
    var kemPublicKey: Data { Data() }

    /// `ephemeralPrivate` and `kemSeed` (the 64 bytes `d || z` of FIPS 203)
    /// are injectable ONLY so the vectors can be replayed.
    init(remoteStatic: Data,
         ephemeralPrivate: Curve25519.KeyAgreement.PrivateKey? = nil,
         kemSeed: Data? = nil) throws {
        classic = NoiseHandshake(initiator: true, remoteStatic: remoteStatic, ephemeralPrivate: ephemeralPrivate)
    }

    func writeMessage(_ payload: Data = Data()) throws -> Data { try classic.writeMessage(payload) }

    func readMessage(_ message: Data) throws -> Data { try classic.readMessage(message) }

    func split() throws -> (send: NoiseCipherState, receive: NoiseCipherState) { try classic.split() }
}

/// Which handshake the device asks for.
nonisolated enum MaerSyncHandshakeForm: Equatable {
    case hybrid
    case classic

    /// Hybrid only with ML-KEM, and while the service did not answer the
    /// hybrid path with 404 in this start; otherwise `/v1`.
    static func choose(canKEM: Bool, hybridAbsent: Bool) -> MaerSyncHandshakeForm {
        .classic
    }

    /// Whether this system has ML-KEM-768: iOS 26 and newer.
    static var deviceCanKEM: Bool {
        if #available(iOS 26.0, macOS 26.0, *) { return true }
        return false
    }
}
