// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Fair round robin over several ordered lists: the first of every list,
/// then the second, and so on, capped at `limit`. Each list keeps its
/// order, an empty list falls away. With `key`, an element whose key came
/// before is dropped and does not count toward the limit.
nonisolated enum RoundRobin {
    static func merge<T>(_ lists: [[T]], limit: Int, key: ((T) -> String)? = nil) -> [T] {
        var out: [T] = []
        var seen = Set<String>()
        let longest = lists.map(\.count).max() ?? 0
        for index in 0..<longest {
            for list in lists where index < list.count {
                guard out.count < limit else { return out }
                let candidate = list[index]
                if let key, !seen.insert(key(candidate)).inserted { continue }
                out.append(candidate)
            }
        }
        return out
    }
}
