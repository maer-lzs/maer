// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Pure content-identity token for change detection.
/// Convention: never detect content changes via `count`. Same count with
/// swapped content (a replaced subscription) must produce a DIFFERENT token.
enum ContentToken {
    /// Order-insensitive identity of a string collection: XOR of per-element
    /// FNV-1a hashes. Deterministic across processes (no `Hasher` seed), so
    /// it is testable; order-insensitive so callers can feed sets or arrays
    /// whose ordering is incidental.
    nonisolated static func of(_ elements: some Sequence<String>) -> UInt64 {
        var acc: UInt64 = 0
        for element in elements {
            acc ^= StableHash.fnv1a64(element)
        }
        return acc
    }
}
