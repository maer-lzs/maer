// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Why the player writes a position. Every caller of the sync names its
/// occasion; before, only "forced or not" arrived, and a position written on
/// a device could not be traced back to a pause, a seek or the background.
///
/// Two questions decide: `isDeliberate`, every occasion except the timer
/// tick, and `needsOwnStand`, the occasions that write only a stand the
/// device heard itself.
nonisolated enum SyncOrigin: String, CaseIterable, Sendable {
    /// The periodic timer tick while the player is loaded.
    case tick
    /// The audio session was interrupted (a call, another app).
    case interruption
    /// While paused, playback went back to a file it had left out: the place
    /// now replaces the stand the pause or the end wrote.
    case wentBack
    /// The state restored after a crash is flushed on load.
    case restoreFlush
    /// The item was started over, and its first second was heard.
    case restart
    /// The book reached its end.
    case bookEnd
    case pause
    case seek
    case stop
    /// The app went to the background or became inactive.
    case background
    /// The user confirmed writing a lower position.
    case confirmLower
    /// The user confirmed a series of lock-screen skips.
    case confirmLockscreenJump
    /// A chapter entry of Up Next positioned its book at the chapter. The
    /// queue started it, not the person, so a backward jump meets the guard.
    case chapterEntry
    /// The player reached another device's place while an older write of this
    /// one was on its way: the server gets that place back. Nothing was heard.
    case arrival
    /// A minute was heard here since another device's place could not be
    /// reached: the place here is the later word, also when it lies behind.
    case heardOn

    /// A deliberate occasion forces the write: past the five-second
    /// threshold, and as a follow-up round when a write is in flight.
    var isDeliberate: Bool { self != .tick }

    /// The occasions that only carry the stand the device heard: they write
    /// only when it owes one (`SyncState.owesStand`). The person's own acts
    /// (a jump, a restart, a confirmation) write in any state.
    var needsOwnStand: Bool {
        switch self {
        case .pause, .stop, .background, .interruption, .wentBack: return true
        default: return false
        }
    }

    /// The occasions that carry what the device heard while no source has
    /// answered its start yet: the tick, the occasions of its own stand, the
    /// stand restored from the device's backup and the end of the book, which
    /// carries finished, the first second of a start over, and the minute
    /// after a missed place. They queue instead of writing
    /// (`SyncPlan.Gate.queueOnly`); the person's own jumps keep their gate.
    var queuesUntilAnswered: Bool { self == .tick || self == .bookEnd || self == .restoreFlush || self == .restart || self == .heardOn || needsOwnStand }
}
