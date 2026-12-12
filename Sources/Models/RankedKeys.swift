// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Values by key, ranked: the highest value first, a tie by key ascending,
/// so the order is the same on every device.
nonisolated enum RankedKeys {
    static func ranked<V: Comparable>(_ values: [String: V]) -> [(key: String, value: V)] {
        values.sorted { first, second in
            first.value != second.value ? first.value > second.value : first.key < second.key
        }
            .map { (key: $0.key, value: $0.value) }
    }

    /// The `limit` highest values; the dictionary itself when it holds no more.
    static func top<V: Comparable>(_ values: [String: V], limit: Int) -> [String: V] {
        guard values.count > limit else { return values }
        return Dictionary(uniqueKeysWithValues: ranked(values).prefix(max(limit, 0)).map { ($0.key, $0.value) })
    }
}
