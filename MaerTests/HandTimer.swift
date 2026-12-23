// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation

/// The timer of a channel that a test ends by hand, handed in where the app
/// takes `pause:`. Nothing waits for a clock: a pause stands until `end`.
@MainActor
final class HandTimer {
    private var standing: [(seconds: Double, waiter: CheckedContinuation<Void, Never>)] = []

    /// The pauses standing now, in the order they began.
    var seconds: [Double] { standing.map(\.seconds) }

    func pause(_ seconds: Double) async {
        await withCheckedContinuation { standing.append((seconds, $0)) }
    }

    /// Ends every pause that stands now; what follows it runs right after.
    func end() {
        let ending = standing
        standing = []
        ending.forEach { $0.waiter.resume() }
    }
}
#endif
