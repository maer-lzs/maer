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

    /// How many plays an account holds.
    static let limit = 1000
    /// How many equal refusals in a row end a pass: the server then refuses
    /// them all, as a proxy does whose server stopped.
    static let equalRefusals = 3

    /// The name of an account in the list: https after http, another case or
    /// a port that says nothing leave it the same.
    static func account(service: String, server: String, user: String) -> String {
        service + "|" + ServerAddressSwitch.accountName(address: server, user: user)
    }

    /// The same for an HTTP status: an error of the server leaves open what
    /// it did, and no other one counted. None says the song is gone: a proxy
    /// whose server stopped answers 404 for every address.
    static func fate(ofStatus status: Int) -> Fate {
        StatusMeaning.isServerFailure(status: status) ? .underway : .waits
    }

    /// Whether a play sent without an answer counts as arrived: its song was
    /// last played then or later, or the server does not say. `slackMs` is
    /// how far the server's moment may lie before the one of this device.
    static func arrived(heardMs: Double, last: LastPlay, slackMs: Double) -> Bool {
        switch last {
        case .at(let ms): ms >= heardMs - slackMs
        case .never: false
        case .unnamed: true
        }
    }

    /// The moment that goes out: its own, or the later one the server has. A
    /// server that takes the moment as it comes would set its date back.
    static func sentMs(heardMs: Double, last: LastPlay) -> Double {
        if case .at(let ms) = last { return max(ms, heardMs) }
        return heardMs
    }
}
