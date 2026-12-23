// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A line of waiting with counted places, one value type for the stream
/// planner and the sizing gate: at most `width` hold a place at once, the
/// others wait in the order they came. The line only counts and orders;
/// its owner resumes what it hands back, in the owner's own isolation.
/// Every waiter handed in comes back exactly once: by a freed place, a
/// jump, a give-up or the drain at a stop. Pure.
nonisolated struct TurnLine<Key: Equatable, Waiter> {
    let width: Int
    /// How many hold a place now.
    private(set) var running = 0
    private var line: [(key: Key, waiter: Waiter)] = []

    init(width: Int) {
        self.width = width
    }

    /// How many wait for a place.
    var waitingCount: Int { line.count }

    /// Takes a place when one is free and nobody waits; `force` takes one
    /// beside the ones running, past the width.
    mutating func take(force: Bool = false) -> Bool {
        guard force || (running < width && line.isEmpty) else { return false }
        running += 1
        return true
    }

    /// Joins the end of the line.
    mutating func wait(_ key: Key, _ waiter: Waiter) {
        line.append((key, waiter))
    }

    /// A place is given back: the first waiter takes it over and is handed
    /// back to be resumed, or the place is free. A place taken past the
    /// width (`jump`, a forced `take`) is handed to nobody: whoever still
    /// holds one serves the line when it leaves.
    mutating func leave() -> Waiter? {
        guard running <= width, !line.isEmpty else {
            running -= 1
            return nil
        }
        return line.removeFirst().waiter
    }

    #if DEBUG
    /// For a witness: whether `key` stands in the line, waiting for a place.
    func isWaiting(_ key: Key) -> Bool { line.contains { $0.key == key } }
    #endif

    /// The waiter of `key` takes a place now, beside the ones running.
    mutating func jump(_ key: Key) -> Waiter? {
        guard let at = line.firstIndex(where: { $0.key == key }) else { return nil }
        running += 1
        return line.remove(at: at).waiter
    }

    /// The waiter of `key` leaves the line without a place.
    mutating func giveUp(_ key: Key) -> Waiter? {
        guard let at = line.firstIndex(where: { $0.key == key }) else { return nil }
        return line.remove(at: at).waiter
    }

    /// Everyone waiting goes at once, each with a place: a stop.
    mutating func drain() -> [Waiter] {
        let all = line.map(\.waiter)
        running += all.count
        line = []
        return all
    }
}
