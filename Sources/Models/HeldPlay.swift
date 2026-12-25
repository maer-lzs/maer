// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A play a music server did not take when it was heard: the song, the
/// account it was heard under and the moment. It goes out later, once.
nonisolated struct HeldPlay: Codable, Equatable, Sendable {
    /// The song as its server names it.
    let song: String
    /// The service and the account at it (`HeldPlayRule.account`).
    let account: String
    /// The moment of hearing, in milliseconds since 1970.
    let heardMs: Double
    /// Sent without an answer: nobody here knows whether it counted.
    var isUnderway: Bool
}

/// When a song was played last, as its server says it.
nonisolated enum LastPlay: Equatable, Sendable {
    case at(ms: Double)
    case never
    /// The server names no moment for this song.
    case unnamed
}

nonisolated enum HeldPlayRule {
    /// What a failed send leaves of a play.
    enum Fate: Equatable, Sendable {
        /// It did not count, and may at another time.
        case waits
        /// It may have counted.
        case underway
        /// The server will never take it.
        case gone
    }

    static let limit = 1000

    static func account(service: String, server: String, user: String) -> String {
        service + "|" + ServerAddressSwitch.accountName(address: server, user: user)
    }

    static func fate(of failure: any Error) -> Fate { .gone }

    static func arrived(heardMs: Double, last: LastPlay, slackMs: Double) -> Bool { false }

    static func sentMs(heardMs: Double, last: LastPlay) -> Double { heardMs }
}
