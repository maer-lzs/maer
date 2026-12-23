// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What the release of an Audiobookshelf server says about a stored access.
nonisolated enum ServerRelease {
    /// Whether a server of this version refuses every access without an
    /// expiry: from 3.0 on. Pure.
    static func endedLongLivedAccess(version: String?) -> Bool { false }
}
