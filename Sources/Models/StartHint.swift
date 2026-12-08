// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The notice a start says about where its position came from.
nonisolated enum StartHint {
    /// A start from this device's own state says so; a start from the
    /// server's position says it was adopted, unless it starts over or the
    /// position is this device's own last push (the flushed witness), newer
    /// than the server's entry. A fresh title says nothing. Pure.
    static func notice(offlineFallback: Bool, restoredFromLocal: Bool, restoredFromFlushed: Bool,
                       serverProgress: Double, restart: Bool) -> PlaybackNotice? {
        if offlineFallback || restoredFromLocal { return .localUsed }
        if serverProgress > 0 && !restart && !restoredFromFlushed { return .serverAdopted }
        return nil
    }
}
