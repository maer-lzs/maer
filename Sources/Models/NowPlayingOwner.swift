// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Which player model may clear the lock screen when it stops: the one that
/// wrote it last, or any while nobody claims it. An older model that stops
/// later, as the player an overtaken open built, leaves the newer session's
/// lock screen standing.
nonisolated enum NowPlayingOwner {
    static func clears(stopping: ObjectIdentifier, lastWriter: ObjectIdentifier?) -> Bool {
        lastWriter == nil || lastWriter == stopping
    }
}
