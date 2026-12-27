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
