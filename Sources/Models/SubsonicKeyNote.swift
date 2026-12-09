// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The one line under the Subsonic API key field: what the key does at
/// this address.
nonisolated enum SubsonicKeyNote: Equatable {
    /// The server offers key sign-in and the field is still empty.
    case offered
    /// A key is in play, but the address is plain: the wire takes the token.
    case needsEncryption
    /// The client signs in with the key alone; the password stays here.
    case signedInWithKey
    /// The field is filled, the server answered that it offers no key
    /// sign-in, so the password signs in.
    case notOffered

    /// The line for a form state, or none. Pure.
    /// - Parameters:
    ///   - keyFilled: the person's key field holds a key.
    ///   - keyMayTravel: the address is one the key may go to (https).
    ///   - offered: the server offers key sign-in.
    ///   - offerKnown: the server was asked whether it offers it.
    ///   - keyInPlay: offered, or chosen at this address before.
    ///   - signedInWithKey: the client's sign-in at this address is the key.
    static func below(keyFilled: Bool, keyMayTravel: Bool, offered: Bool, offerKnown: Bool,
                      keyInPlay: Bool, signedInWithKey: Bool) -> SubsonicKeyNote? {
        if !keyMayTravel { return keyFilled || keyInPlay ? .needsEncryption : nil }
        if !keyFilled { return offered ? .offered : nil }
        if signedInWithKey { return .signedInWithKey }
        return offerKnown && !offered ? .notOffered : nil
    }
}
