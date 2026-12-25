// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The values a Subsonic server keeps under its key, taken from the key
/// without the port to the key with it. Since the port belongs to the key
/// (`ServerAddressSwitch.subsonicKey`), a server at a port that is not the default
/// of its scheme found its sign-in mode, the key offer, its type, its
/// version and the rekey marker under the old key and started without
/// them. The start takes them over once, before the first client is built.
nonisolated enum SubsonicKeyMove {
    /// Every value kept per server key. `subsonicApiVersion.` is kept per
    /// server key too, but does not move: under the host alone it may be
    /// another server's, and a server that needs the old version answers
    /// error 30 once more and keeps it under its own key.
    static let prefixes = ["subsonicSignIn.", "subsonicKeyOffered.", "subsonicType.",
                           "subsonicServerVersion.", "navidromeRekeyed."]

    /// One value's way from its old key to its new one.
    struct Move: Equatable, Sendable {
        let from: String
        let to: String
    }

    /// The moves for a stored address: none at the default port of its
    /// scheme, where the key stayed the same, and none for an address that
    /// does not read.
    static func moves(address: String) -> [Move] {
        guard let url = ServerAddressSwitch.address(of: address),
              ServerAddressSwitch.foreignPort(scheme: url.scheme, port: url.port) != nil else { return [] }
        let old = ServerAddressSwitch.subsonicKey(of: url, withPort: false)
        let new = ServerAddressSwitch.subsonicKey(of: url)
        return prefixes.map { Move(from: $0 + old, to: $0 + new) }
    }

    /// The server at `old` goes on at `new`: what it said of itself goes along,
    /// where nothing is kept there. Once, at the move.
    static func follow(from old: String, to new: String, defaults: UserDefaults = AppStorageKeys.store) {
        guard let old = ServerAddressSwitch.address(of: old).map({ ServerAddressSwitch.subsonicKey(of: $0) }),
              let new = ServerAddressSwitch.address(of: new).map({ ServerAddressSwitch.subsonicKey(of: $0) }) else { return }
        for prefix in prefixes where defaults.object(forKey: prefix + new) == nil {
            // may be nil: the server never said it
            AppStorageKeys.set(defaults.object(forKey: prefix + old), for: prefix + new, in: defaults)
        }
    }

    /// Copies each value whose new key is empty; the old key stays, it is
    /// also the key of the same host at its default port. Once: a mark ends
    /// it, or the next start would bring back from the old key a sign-in
    /// the person had forgotten under the new one.
    @discardableResult
    static func run(address: String = AppStorageKeys.subsonicServerURLValue,
                    defaults: UserDefaults = AppStorageKeys.store) -> [Move] {
        guard !defaults.bool(forKey: AppStorageKeys.subsonicPortKeysMoved) else { return [] }
        defer { defaults.set(true, forKey: AppStorageKeys.subsonicPortKeysMoved) }
        // The move of the key field runs right after this one and shipped
        // with it: its mark says that this one ran before it had its own.
        guard !defaults.bool(forKey: AppStorageKeys.subsonicKeyFieldMoved) else { return [] }
        var done: [Move] = []
        for move in moves(address: address) {
            guard defaults.object(forKey: move.to) == nil,
                  let kept = defaults.object(forKey: move.from) else { continue }
            defaults.set(kept, forKey: move.to)
            Logger.music.notice("SUBSONIC key moved \(move.from, privacy: .private(mask: .hash)) to \(move.to, privacy: .private(mask: .hash))")
            done.append(move)
        }
        return done
    }
}
