// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The new order of a playlist after a move, in the places of the list
/// view's `onMove`: the moved titles land before `destination`, counted in
/// the list before the move. A place that is not in the list gives nothing:
/// the page computed its places from the list it drew, and a sync may have
/// shortened the list since. A destination past the end is the end.
nonisolated enum PlaylistMove {
    static func reordered(_ ids: [String], from source: IndexSet, to destination: Int) -> [String]? {
        guard !source.isEmpty, source.allSatisfy({ ids.indices.contains($0) }) else { return nil }
        var rest = ids
        let moved = source.map { ids[$0] }
        for i in source.sorted(by: >) { rest.remove(at: i) }
        let insertAt = min(max(0, destination - source.filter { $0 < destination }.count), rest.count)
        rest.insert(contentsOf: moved, at: insertAt)
        return rest
    }
}
