// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A name this device keeps for itself (the device id a server knows it by,
/// the account that owns the stock) read from the defaults and from its
/// second place in the keychain. Pure.
nonisolated enum StoredIdentity {
    enum Decision: Equatable {
        /// The defaults hold it.
        case use(String)
        /// Only the keychain holds it: it goes back into the defaults.
        case restore(String)
        /// Neither reads now: nothing is written, the way waits.
        case hold
        /// Neither holds one: a new one is made.
        case create
    }

    /// `defaultsValue`: the text in the defaults; `defaultsHoldsOther`: the
    /// key stands but holds no text; `keychainValue`, `keychainReadable`:
    /// the second place.
    static func decide(defaultsValue: String?, defaultsHoldsOther: Bool,
                       keychainValue: String?, keychainReadable: Bool) -> Decision {
        if let defaultsValue, !defaultsValue.isEmpty { return .use(defaultsValue) }
        return .create
    }
}
