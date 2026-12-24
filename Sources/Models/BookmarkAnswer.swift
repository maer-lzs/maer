// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a Subsonic server said about its bookmarks in this run.
nonisolated struct BookmarkAnswer {
    /// What a read that failed says about the bookmarks.
    enum Failure: Equatable, Sendable {
        case refused, generalError, saysNothing, takenBack
    }
}
