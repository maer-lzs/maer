// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Synchronization

/// An engine whose jump waits until the case lets it land. The system's own
/// ends a jump of an item that is not ready within the same step, or after a
/// while: then a case that asks for the time between met it or not. The one
/// jump after `holdNextJump` waits, every other one lands at once, and the
/// item it names never loads, so its clock moves nothing.
nonisolated final class HeldJumpPlayer: AVQueuePlayer {
    private struct Held: Sendable {
        var isNext = false
        var landing: (@Sendable (Bool) -> Void)?
    }
    private let held = Mutex(Held())
    private let still = AVPlayerItem(url: URL(fileURLWithPath: "/dev/null"))

    override var currentItem: AVPlayerItem? { still }

    func holdNextJump() { held.withLock { $0.isNext = true } }

    /// The held jump arrives; without one nothing is held any more.
    func letItLand() {
        let landing = held.withLock { state in
            defer { state = Held() }
            return state.landing
        }
        landing?(true)
    }

    override func seek(to time: CMTime, completionHandler: @escaping @Sendable (Bool) -> Void) {
        let (waits, before) = held.withLock { state -> (Bool, (@Sendable (Bool) -> Void)?) in
            guard state.isNext else { return (false, nil) }
            defer { state = Held(landing: completionHandler) }
            return (true, state.landing)
        }
        // Held again: the one held before ends unfinished, as with the system.
        before?(false)
        if !waits { completionHandler(true) }
    }

    /// The model asks this for the observer it hung on the engine before.
    override func removeTimeObserver(_ observer: Any) {}
}
#endif
