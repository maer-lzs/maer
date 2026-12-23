// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a typed playlist name comes to, for the device's lists and for the
/// server's alike: the name without the spaces and line breaks around it,
/// or nil when nothing else was typed. A list without a name cannot be told
/// apart from the others.
nonisolated enum PlaylistNaming {
    static func name(typed raw: String) -> String? {
        let name = SourcePageWrite.typed(raw)
        return name.isEmpty ? nil : name
    }

    /// The name a list's page shows: the one its rename gave, else the one
    /// the page was opened with.
    static func shown(renamed: String?, opened: String) -> String {
        renamed ?? opened
    }
}
