// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The renewal of an expiring access to an Audiobookshelf server.
nonisolated enum TokenRenewal {
    /// Where the renewal token and a renewed access are kept.
    struct Door: Sendable {
        var read: @Sendable () -> Secret?
        var saveRenewal: @Sendable (Secret) -> Void
        var deleteRenewal: @Sendable () -> Void
        var saveAccess: @Sendable (Secret) -> Void

        static let keychain = Door(read: { nil }, saveRenewal: { _ in }, deleteRenewal: {}, saveAccess: { _ in })
    }
}
