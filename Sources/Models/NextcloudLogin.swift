// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The sign-in at a Nextcloud in the browser, not there yet.
nonisolated enum NextcloudLogin {
    static let limit: TimeInterval = 20 * 60
    static func belongs(_ named: URL, to typed: URL) -> Bool { true }
    static func address(named: String, typed: URL) -> String { named }
}
