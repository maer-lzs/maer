// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Red stub: the deletion marks of the playlists as today, one type or none.
nonisolated enum PlaylistTombstones {
    static func marks(_ raw: Any?) -> [String: Double] {
        (raw as? [String: Double]) ?? [:]
    }

    static func merged(_ marks: [String: Double], over raw: Any?) -> [String: Any] {
        marks
    }
}
