// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The id of a feed's episode as it leaves the app toward Siri, Shortcuts
/// and the device's search.
nonisolated enum OutwardEpisodeId {
    static func of(_ guid: String) -> String { guid }

    /// Whether `id` names the episode with this guid.
    static func names(_ id: String, guid: String) -> Bool { id == guid }
}

/// The title of a show as it leaves the app.
nonisolated enum OutwardShowTitle {
    static func of(title: String, feedURL: String) -> String { title }
}
