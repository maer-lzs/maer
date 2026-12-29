// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The access a stream was built with, against the one that holds now. An
/// Audiobookshelf server from 3.0 gives an access that expires; a stream
/// asset keeps the headers it was built with, and every range it asks after
/// the expiry is refused. The player then waits without an error (measured
/// at 3.0.0), so a renewal reaches a stream only through a new asset.
nonisolated enum StreamAccess {
    /// Whether the sign-in of the source changed since the stream was built
    /// with `built`. A stream built without one (a file, a station, a free
    /// source) never changes, and neither does one whose source has none
    /// now or cannot read it: nothing better could be built. Pure.
    static func changed(built: [String: String]?, now: [String: String]?) -> Bool {
        guard let built, !built.isEmpty, let now, !now.isEmpty else { return false }
        return built != now
    }

    /// The time between the looks and the asks, in units of `unit`: a second
    /// in the app, less where a wait is measured.
    struct Pace: Sendable {
        var unit: Duration = .seconds(1)

        /// How often a playing stream is looked at whether its place moves:
        /// two looks at the same place are a stand.
        var look: Duration { unit * 2 }

        /// How long a stream stands still before its source is asked whether
        /// the access holds, for each ask of one wait. The waits grow: the
        /// access can also expire during a long wait for the network.
        func wait(beforeAsk ask: Int) -> Duration {
            switch ask {
            case 0: unit * 2
            case 1: unit * 10
            case 2: unit * 30
            default: unit * 60
            }
        }
    }
}
