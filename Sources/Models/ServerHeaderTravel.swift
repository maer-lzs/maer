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
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let document = raw as? [String: Any],
              let version = document["v"] as? Int else { return .unreadable }
        guard version <= 1 else { return .newerFormat(version) }
        guard let entries = document["e"] as? [String: Any] else { return .unreadable }
        var out: [String: Entry] = [:]
        for (key, value) in entries where key.hasPrefix(prefix) {
            let address = String(key.dropFirst(prefix.count))
            // Only the one key of its own address: another spelling would
            // be a second entry for one server.
            guard let url = URL(string: address), ServerHeaderRule.key(url) == address,
                  let fields = value as? [String: Any], let list = fields["h"] as? [Any] else { continue }
            let at = (fields["t"] as? Double) ?? 0
            guard !list.isEmpty else {
                out[key] = Entry(headers: [], at: at)
                continue
            }
            // Every header the rule refuses falls, as when it is entered: a
            // block of another device never brings in a forbidden one.
            let headers = list.compactMap { item -> ServerHeaderRule.Header? in
                guard let pair = item as? [String: Any], let name = pair["name"] as? String,
                      let value = pair["value"] as? String else { return nil }
                let header = ServerHeaderRule.Header(name: name, value: value)
                return ServerHeaderRule.refusal(of: header) == nil ? header : nil
            }
            // A list refused whole is no tombstone: it removes nothing.
            guard !headers.isEmpty else { continue }
            out[key] = Entry(headers: headers, at: at)
        }
        return .entries(out)
    }

    /// Per server the newer moment; on an equal moment the own entry stays.
    static func merged(own: [String: Entry], theirs: [[String: Entry]]) -> [String: Entry] {
        var out = own
        for entries in theirs {
            for (key, entry) in entries {
                if let held = out[key], entry.at <= held.at { continue }
                out[key] = entry
            }
        }
        return out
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
        // Two items of the iCloud keychain do not arrive together: a moment
        // without its headers counts for nothing, and the device's own
        // moment stays, so it loses rather than wins wrongly.
        guard let item, item.d == digest(current), item.t > own else { return own }
        return item.t
    }

    /// The entries this device carries for the account `owner`: every server
    /// of the directory noted under it, and the servers noted under no
    /// account, which the first account takes with their moment (zero
    /// without one). A server in the directory without headers in the
    /// table is a tombstone.
    static func travelling(table: [String: [ServerHeaderRule.Header]], directory: [String: Noted],
                           items: [String: MomentItem], owner: String) -> [String: Entry] {
        var out: [String: Entry] = [:]
        for server in Set(table.keys).union(directory.keys) {
            let noted = directory[server]
            // Another account's headers stay on the device and do not travel.
            if let holder = noted?.o, holder != owner { continue }
            let headers = table[server] ?? []
            let at = moment(own: noted?.t ?? 0, item: items[server], current: headers)
            out[prefix + server] = Entry(headers: headers, at: at)
        }
        return out
    }

    /// The servers the first account takes: noted under no account, or not
    /// noted at all, with their moment or zero.
    static func taken(table: [String: [ServerHeaderRule.Header]], directory: [String: Noted],
                      owner: String) -> [String: Noted] {
        var out = directory
        for server in Set(table.keys).union(directory.keys) where directory[server]?.o == nil {
            out[server] = Noted(t: directory[server]?.t ?? 0, o: owner)
        }
        return out
    }
}
