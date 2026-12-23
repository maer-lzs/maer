// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import os

/// Where a heavy seam ran: each seam that must stay off the main thread
/// notes itself here in debug builds, and a witness asks whether it ran on
/// the main thread. A `dispatchPrecondition` would stop the whole test run
/// at the first seam that still runs there; the probe lets the witness say
/// which one.
nonisolated enum OffMainProbe {
    #if DEBUG
    private static let onMain = OSAllocatedUnfairLock<Set<String>>(initialState: [])
    private static let noted = OSAllocatedUnfairLock<Set<String>>(initialState: [])

    /// Notes that `seam` runs now, and whether it does on the main thread.
    static func note(_ seam: String) {
        noted.withLock { _ = $0.insert(seam) }
        guard pthread_main_np() != 0 else { return }
        onMain.withLock { _ = $0.insert(seam) }
    }

    /// Whether `seam` ran on the main thread since the last `forget`.
    static func ranOnMain(_ seam: String) -> Bool {
        onMain.withLock { $0.contains(seam) }
    }

    /// Whether `seam` noted itself since the last `forget`: one that never
    /// did would read as never on the main thread.
    static func ran(_ seam: String) -> Bool {
        noted.withLock { $0.contains(seam) }
    }

    static func forget(_ seam: String) {
        noted.withLock { _ = $0.remove(seam) }
        onMain.withLock { _ = $0.remove(seam) }
    }
    #else
    static func note(_ seam: String) {}
    #endif
}
