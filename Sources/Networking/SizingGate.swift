// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// At most `width` covers are brought to display or cell size at once; the
/// others wait in the order they asked. Bringing a large cover to size
/// decodes it whole, so eight cells at once held eight decodes (measured:
/// 610 MB peak for eight 3000 px covers, 194 MB one after the other). A
/// waiter whose task is cancelled, a cell that left the screen, gives its
/// place up without decoding.
actor SizingGate {
    /// The places and the waiting, in the order they asked (`TurnLine`).
    private var line: TurnLine<UUID, CheckedContinuation<Void, Error>>
    /// The most that ran at once since the start, for the witness.
    private(set) var mostAtOnce = 0
    /// How many hold a place or wait for one, for the witness: it lets the
    /// next ask only after the last one stands in the gate.
    var asked: Int { line.running + line.waitingCount }

    init(width: Int) {
        line = TurnLine(width: width)
    }

    /// Waits for a place; throws `CancellationError` when the task is
    /// cancelled before its turn. Every `enter` that returns is followed
    /// by one `leave`.
    func enter() async throws {
        if line.take() {
            mostAtOnce = max(mostAtOnce, line.running)
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (turn: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    turn.resume(throwing: CancellationError())
                    return
                }
                line.wait(id, turn)
            }
        } onCancel: {
            Task { await self.giveUp(id) }
        }
    }

    /// The place goes to the first waiter, or is free.
    func leave() {
        line.leave()?.resume()
    }

    /// A cancelled waiter leaves the line. One that already got its place
    /// runs and leaves as usual.
    private func giveUp(_ id: UUID) {
        line.giveUp(id)?.resume(throwing: CancellationError())
    }
}
