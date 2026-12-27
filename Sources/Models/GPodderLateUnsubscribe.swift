// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What changed in the subscriptions of a gpodder account since a moment: the
/// last word on each feed, and the server's own time in seconds.
nonisolated struct GPodderSubscriptionChanges: Equatable, Sendable {
    let add: [String]
    let remove: [String]
    let timestamp: Int
}

/// What becomes of a feed left while gpodder was switched off. Somebody may
/// follow it on another device since, so the server is asked first, and every
/// doubt keeps the subscription. Pure.
nonisolated enum GPodderLateUnsubscribe {
    enum Step: Equatable, Sendable {
        /// Nobody sent it since: it leaves the server.
        case goesOut
        /// Somebody follows it, or nobody can tell: it stays, and the removal
        /// is over.
        case stays
        /// No answer to go by: neither side changes, the next round asks again.
        case waits
    }

    /// A server whose clock lies further from the device's names no time to
    /// go by.
    static let clockLimit: Double = 86_400

    /// The moment to ask from, in the server's seconds: when the feed was
    /// left, moved by the distance of the two clocks and one second earlier,
    /// because a server may leave out the very second it is asked for.
    /// `serverSeconds` arrived at `receivedMs`. Nil where the clocks tell
    /// nothing.
    static func since(leftMs: Double, serverSeconds: Int, receivedMs: Double) -> Int? {
        let distance = Double(serverSeconds) - receivedMs / 1000
        guard leftMs <= receivedMs, abs(distance) <= clockLimit,
              let since = WholeNumber.of((leftMs / 1000 + distance).rounded(.down) - 1) else { return nil }
        return max(0, since)
    }

    /// `added` and `removed`: whether the answer names the feed there. One
    /// removed while the round runs is decided by the next list.
    static func step(added: Bool, removed: Bool) -> Step {
        if added { return .stays }
        return removed ? .waits : .goesOut
    }
}
