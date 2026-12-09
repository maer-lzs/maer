// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Loads for a row of keys, side by side, answered in the order of the
/// keys, so a CarPlay page waits for its pictures together and not one
/// after another before it lays its template.
nonisolated enum InOrderLoads {
    /// The same, with at most `limit` loads at once. The CarPlay pages load
    /// their pictures from memory and disk only (`Artwork.thumbnail`); a
    /// caller that asks the network through this gets up to `limit` requests
    /// at once and must check that against the host rule (`HostCourtesy`).
    static func all<Key: Sendable, Value: Sendable>(_ keys: [Key], atMost limit: Int,
                                                    _ load: @escaping @Sendable (Key) async -> Value) async -> [Value] {
        await withTaskGroup(of: (Int, Value).self) { group in
            var answers = [Value?](repeating: nil, count: keys.count)
            var next = 0
            while next < keys.count, next < max(limit, 1) {
                let (index, key) = (next, keys[next])
                group.addTask { (index, await load(key)) }
                next += 1
            }
            for await (index, value) in group {
                answers[index] = value
                if next < keys.count {
                    let (index, key) = (next, keys[next])
                    group.addTask { (index, await load(key)) }
                    next += 1
                }
            }
            return answers.compactMap { $0 }
        }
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
