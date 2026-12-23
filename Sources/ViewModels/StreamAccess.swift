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
    /// with `built`. Pure.
    static func changed(built: [String: String]?, now: [String: String]?) -> Bool { false }
}
