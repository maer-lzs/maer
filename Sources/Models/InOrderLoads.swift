// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Loads for a row of keys, answered in the order of the keys.
nonisolated enum InOrderLoads {
    static func all<Key: Sendable, Value: Sendable>(_ keys: [Key],
                                                    _ load: @escaping @Sendable (Key) async -> Value) async -> [Value] {
        var out: [Value] = []
        for key in keys { out.append(await load(key)) }
        return out
    }
}
