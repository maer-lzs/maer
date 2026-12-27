// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// How a Nextcloud shows itself, and the forms its app "GPodder Sync"
/// speaks where they differ from the gpodder API. Pure.
nonisolated enum NextcloudServer {
    /// Whether a body is the open page of a Nextcloud.
    static func isStatus(_ body: Data) -> Bool { false }

    /// A moment in UTC with its zone named.
    static func zoned(_ timestamp: String) -> String { timestamp }
}
