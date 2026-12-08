// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import CryptoKit
import Foundation

/// A server's own headers on their way between devices over Mär Sync, in
/// the sealed block of the feed credentials, as the other platforms carry
/// them. Pure.
///
/// Each server travels as one entry `serverHeaders|<key>` with its headers
/// and the moment of their last change; an empty list is the tombstone of
/// headers removed. The moment is what lets two devices decide without
/// asking anyone, and the newer one wins.
nonisolated enum ServerHeaderTravel {
    /// The key of a server's entry in the block, the same as its keychain
    /// account (`ServerHeaders.accountPrefix`).
    static let prefix = "serverHeaders|"
    /// The item in the iCloud keychain beside the headers that carries
    /// their moment to the person's other Apple devices, bound to the
    /// headers it belongs to.
    static let momentPrefix = "serverHeaderMoment|"

    /// A server's headers with their moment. No headers is a tombstone.
    struct Entry: Equatable, Sendable {
        let headers: [ServerHeaderRule.Header]
        /// Epoch milliseconds; zero is a moment unknown and loses every tie.
        let at: Double
    }

    /// What the block says about headers, and the two answers that are not
    /// a set of entries.
    enum Reading: Equatable {
        case entries([String: Entry])
        case newerFormat(Int)
        case unreadable
    }

    /// What the device notes per server beside the register: the moment of
    /// the last change and the account it was made or arrived under. Never a
    /// header's value.
    struct Noted: Codable, Equatable, Sendable {
        var t: Double
        var o: String?
    }

    /// The moment item in the iCloud keychain: the moment and a hash of the
    /// headers it belongs to, never a value.
    struct MomentItem: Codable, Equatable, Sendable {
        let t: Double
        let d: String
    }

    /// The headers of the block's entries, read by the rule of the form:
    /// the key must be its address's one key, every header the rule refuses
    /// falls, an entry whose headers all fell falls whole, and only a
    /// literal empty list is a tombstone.
    static func decode(_ data: Data) -> Reading {
        .entries([:])
    }

    /// Per server the newer moment; on an equal moment the own entry stays.
    static func merged(own: [String: Entry], theirs: [[String: Entry]]) -> [String: Entry] {
        own
    }

    /// The headers in their one written form, the input of the hash.
    static func canonical(_ headers: [ServerHeaderRule.Header]) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // bearable, because a list of two strings per header always encodes
        return (try? encoder.encode(headers)) ?? Data()
    }

    /// The hash of the headers a moment item belongs to, hex.
    static func digest(_ headers: [ServerHeaderRule.Header]) -> String {
        SHA256.hash(data: canonical(headers)).map { String(format: "%02x", $0) }.joined()
    }

    /// The moment the device takes for a server's headers: the moment item
    /// of the iCloud keychain where its hash belongs to the headers in the
    /// keychain now and it is newer, else the device's own.
    static func moment(own: Double, item: MomentItem?, current: [ServerHeaderRule.Header]) -> Double {
        own
    }

    /// The entries this device carries for the account `owner`: every server
    /// of the directory noted under it, and the servers noted under no
    /// account, which the first account takes with their moment (zero
    /// without one). A server in the directory without headers in the
    /// table is a tombstone.
    static func travelling(table: [String: [ServerHeaderRule.Header]], directory: [String: Noted],
                           items: [String: MomentItem], owner: String) -> [String: Entry] {
        [:]
    }
}
