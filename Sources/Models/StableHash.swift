// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Hashes that give the same value in every run and on every device,
/// unlike `Hasher`, and the shuffle that follows a seed.
nonisolated enum StableHash {
    /// The FNV offset basis.
    static let fnvBasis: UInt64 = 0xcbf2_9ce4_8422_2325
    /// The start value the feed keys, show ids and position keys were built
    /// with: the FNV basis without its last digit. It must stay, or every
    /// stored key built from it is orphaned (`PodcastIdentity.stableHash`).
    static let legacyBasis: UInt64 = 1_469_598_103_934_665_603

    /// FNV-1a over the UTF-8 bytes of `text`, from `basis`.
    static func fnv1a64(_ text: String, basis: UInt64 = fnvBasis) -> UInt64 {
        var hash = basis
        for byte in text.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    /// The hue of an id, 0 to 1, the same on every device: a station's
    /// identity colour and a playlist's tint.
    static func hue(for id: String) -> Double {
        var generator = RediscoverSections.SplitMix64(seed: fnv1a64(id, basis: legacyBasis))
        return Double(generator.next() % 360) / 360.0
    }

    /// Fisher-Yates over `items`, driven by `generator`, which goes on from
    /// where this shuffle left it.
    static func seededShuffle<T>(_ items: [T], using generator: inout RediscoverSections.SplitMix64) -> [T] {
        var array = items
        guard array.count > 1 else { return array }
        for index in stride(from: array.count - 1, through: 1, by: -1) {
            let swap = Int(generator.next() % UInt64(index + 1))
            array.swapAt(index, swap)
        }
        return array
    }
}
