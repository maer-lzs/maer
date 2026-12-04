// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What the log line of a failed player item says about the failure.
nonisolated enum PlayerFailureLine {
    /// The last event of the item's error log, as the line may use it.
    struct Event: Equatable, Sendable {
        let domain: String
        let status: Int
        let comment: String?
    }

    static func reason(error: Error?, lastEvent: Event?) -> String? {
        error.map { FailureReason.of($0) } ?? lastEvent?.comment
    }
}
