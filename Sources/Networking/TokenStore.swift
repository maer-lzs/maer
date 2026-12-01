// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The token of a sign-in is stored and read back before it holds: what
/// the keychain holds afterwards decides, not what the write answered. A
/// keychain that refuses keeps the token before (measured at
/// `KeychainStore.save`: a failed add or update deletes nothing).
nonisolated enum TokenStore {
    /// NEW: the new token is stored. OLD: another token stands, the one
    /// before. NONE: no token stands. UNREADABLE: a token stands that
    /// cannot be read now; it stops like OLD.
    enum Outcome: Equatable, Sendable { case new, old, none, unreadable }

    static func store(_ token: String, save: (String) -> Bool, read: () -> KeychainRead) -> Outcome {
        _ = save(token)
        switch read() {
        case .value(let value) where value == Secret(token): return .new
        case .value(let value) where !value.isEmpty: return .old
        // There but not readable now: unknown is never empty, it stops.
        case .unreadable, .undecodable: return .unreadable
        default: return .none
        }
    }
}
