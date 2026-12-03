// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A status the service answers again and again on a way of the sync.
nonisolated struct MaerSyncFailing: Equatable {
    /// What one request on a way came to.
    enum Outcome: Equatable {
        /// The service answered with this status outside its named ones.
        case status(Int)
        /// The service answered and the request went through.
        case answered
        /// Anything without a status: the line, an answer that did not read.
        case other
    }

    /// How often the same status has to come in a row on one way.
    static let repeats = 3

    init() {}

    /// What a thrown error counts as on a way.
    static func outcome(of error: Error) -> Outcome { .other }

    mutating func record(_ outcome: Outcome, on way: String, at time: Date) {}

    /// The status that fails, and since when, of the way failing longest.
    var failing: (status: Int, since: Date)? { nil }

    /// Every way that asked fails.
    var everyWayFails: Bool { false }
}
