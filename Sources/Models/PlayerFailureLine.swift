// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What the log line of a failed player item says about the failure: the
/// item's error by its reason (`FailureReason.of`), else the domain and
/// number of the last event of its error log. Never the event's comment:
/// AVFoundation writes the failed address there, and a stream address of
/// Jellyfin or Subsonic carries its access in the query.
nonisolated enum PlayerFailureLine {
    /// The last event of the item's error log, as the line may use it.
    struct Event: Equatable, Sendable {
        let domain: String
        let status: Int
        let comment: String?
    }

    static func reason(error: Error?, lastEvent: Event?) -> String? {
        error.map { FailureReason.of($0) } ?? lastEvent.map { "\($0.domain)=\($0.status)" }
    }
}
