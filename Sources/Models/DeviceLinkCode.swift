// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The form of the recovery key that sealed the travelling feed credentials
/// before the feed key did. Codes are only read now, never made or typed.
/// Pure and Foundation-only.
///
/// **Why the code is the key itself and not a short pairing code.** The
/// binding invariant is that the service must not be able to read the
/// credentials. A short code that the service brokers between two devices
/// is exactly as strong as that code, so the service could try every one of
/// them offline against the block it already holds. Twenty-four letters of
/// this alphabet are 107 bits, which no holder of the block can search.
/// The price is that a person carries twenty-four letters instead of six.
///
/// **The alphabet is letters only**, so typing one needs no switch between
/// the keyboard's layers. `I`, `L`, `O` and `U` are out: the first three are
/// taken for digits, the last turns up in accidental words.
nonisolated enum DeviceLinkCode {
    /// The characters a code may contain, 22 of them.
    static let alphabet = Array("ABCDEFGHJKMNPQRSTVWXYZ")

    /// Characters per code: 24 out of 22 letters are about 107 bits.
    static let length = 24

    /// How much is in a code, rounded down. The alphabet is not a power of
    /// two, so a character is not a whole number of bits and the code is not
    /// a whole number of bytes; the derivation takes the normalized TEXT and
    /// never a byte reading of it. A witness holds it at its number.
    static var entropyBits: Int {
        Int((Double(length) * log2(Double(alphabet.count))).rounded(.down))
    }

    /// Whether a string is already a code in normalized form.
    static func isCode(_ value: String) -> Bool {
        value.count == length && value.allSatisfy { alphabet.contains($0) }
    }
}
