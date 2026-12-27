// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The two rules of pushing a listening position to gpodder, pure.
///
/// Both used to live inside the runner, where nothing drove them: the
/// real-time throttle was marked BEFORE the push went out, so a push that
/// failed still ate the window of the next one, and the batch cursor was
/// set to the moment of writing it, so a position written between
/// gathering the batch and moving the cursor was never `> cursor` and never
/// sent. gpodder had no witness for positions at all until these existed.
nonisolated enum GPodderPushRules {
    /// The real-time push's coalescing: rapid ticks and seeks of ONE
    /// episode collapse into one push per window, unless the position moved
    /// noticeably. A mark is made when a push is attempted and TAKEN BACK
    /// when it fails, so a failed push frees the window instead of eating
    /// it; a success keeps the mark.
    nonisolated struct Throttle: Equatable, Sendable {
        var windowMs: Double = 8_000
        var minimumDelta: Int = 5
        private(set) var marks: [String: Mark] = [:]

        nonisolated struct Mark: Equatable, Sendable {
            var position: Int
            var atMs: Double
        }

        init(windowMs: Double = 8_000, minimumDelta: Int = 5) {
            self.windowMs = windowMs
            self.minimumDelta = minimumDelta
        }

        /// Whether a push for this episode at this position goes out now.
        func shouldPush(_ id: String, position: Int, nowMs: Double) -> Bool {
            guard let last = marks[id] else { return true }
            return nowMs - last.atMs >= windowMs || abs(position - last.position) >= minimumDelta
        }

        /// A push is on its way: from now on the window is taken.
        mutating func noteAttempt(_ id: String, position: Int, nowMs: Double) {
            marks[id] = Mark(position: position, atMs: nowMs)
        }

        /// The push did not land. Only the mark of THAT attempt is taken
        /// back: a newer attempt for the same episode keeps its own.
        mutating func noteFailure(_ id: String, position: Int, nowMs: Double) {
            guard marks[id] == Mark(position: position, atMs: nowMs) else { return }
            marks[id] = nil
        }

        /// Whether no later push of the episode began since the one at `atMs`.
        func isNewest(_ id: String, atMs: Double) -> Bool {
            marks[id].map { $0.atMs <= atMs } ?? true
        }
    }

    /// Whether a stored entry belongs in the batch after the cursor. The
    /// entry's moment is in milliseconds, the cursor in seconds, as the two
    /// stores keep them.
    static func isAfterCursor(entryMs: Double, cursorSeconds: Double) -> Bool {
        entryMs / 1000 > cursorSeconds
    }

    /// The stand of an episode that belongs in the batch, and whether it was
    /// heard through Audiobookshelf: the newer one of the feed's own and that
    /// server's. The feed's goes when it is after the cursor (seconds), the
    /// server's when it is later than the one that went out (`sentMs`).
    static func due(feed: [Double]?, server: [Double]?, feedCursor: Double,
                    sentMs: Double?) -> (stand: [Double], isTheServers: Bool)? {
        let isTheServers = (ProgressMark.timestamp(server) ?? -1) > (ProgressMark.timestamp(feed) ?? -1)
        guard let stand = isTheServers ? server : feed, let atMs = ProgressMark.timestamp(stand),
              isTheServers ? atMs > sentMs ?? -1 : isAfterCursor(entryMs: atMs, cursorSeconds: feedCursor) else { return nil }
        return (stand, isTheServers)
    }

    /// Whether a stand goes to a server that keeps what was written last,
    /// whatever its moment: only one heard after the one held there (`held`,
    /// ms), in whole seconds, as the server keeps them. Where none is held,
    /// every one goes.
    static func goesOver(_ heardMs: Double, held: Double?) -> Bool {
        guard let held else { return true }
        return (heardMs / 1000).rounded(.down) > (held / 1000).rounded(.down)
    }

    /// The same for a place heard just now, `place`: within the second of the
    /// one held (`held`, ms, at `heldPlace`) another place goes too, since two
    /// quick jumps fall into one second and the later one counts. Not for a
    /// round, where two devices would take turns over one second.
    static func goesOverNow(_ heardMs: Double, at place: Int?, held: Double?, heldPlace: Int?) -> Bool {
        if let held, (heardMs / 1000).rounded(.down) == (held / 1000).rounded(.down) { return place != heldPlace }
        return goesOver(heardMs, held: held)
    }

    /// Where the cursor goes after a batch went out: to the moment the
    /// batch was GATHERED, never to the moment of writing the cursor. An
    /// entry written between the two is then still after the cursor and
    /// goes out with the next batch, at worst twice, never not at all.
    static func cursorAfterPush(gatheredAtSeconds: Double) -> Double {
        gatheredAtSeconds
    }

    /// The length an action names beside `position`, 0 for none: the one known
    /// of the stand (`own`, 0 for none), else the feed's while the position
    /// is within it. Beside too short a one every reader takes the episode
    /// for finished.
    static func length(at position: Double, own: Double, feed: Double) -> Double {
        if own > 0 { return own }
        return ProgressMark.holds(feed, at: position) ? feed : 0
    }

    /// The episode's duration as the action's `total`, whole seconds; one
    /// the device cannot count is 0. Before, `Int(duration)` stopped the
    /// app at an infinite duration.
    static func total(_ duration: Double) -> Int {
        WholeNumber.of(duration) ?? 0
    }
}
