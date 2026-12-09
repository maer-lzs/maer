// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Loads for a row of keys, side by side, answered in the order of the
/// keys. CarPlay waited for the covers of a grid, a list's mosaic and the
/// shows one after another before it laid the template.
nonisolated enum InOrderLoads {
    /// The same, with at most `limit` loads at once.
    static func all<Key: Sendable, Value: Sendable>(_ keys: [Key], atMost limit: Int,
                                                    _ load: @escaping @Sendable (Key) async -> Value) async -> [Value] {
        await all(keys, load)
    }

    static func all<Key: Sendable, Value: Sendable>(_ keys: [Key],
                                                    _ load: @escaping @Sendable (Key) async -> Value) async -> [Value] {
        await withTaskGroup(of: (Int, Value).self) { group in
            for (index, key) in keys.enumerated() {
                group.addTask { (index, await load(key)) }
            }
            var answers = [Value?](repeating: nil, count: keys.count)
            for await (index, value) in group { answers[index] = value }
            return answers.compactMap { $0 }
        }
    }
}
