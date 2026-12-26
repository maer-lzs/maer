// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The second, later question to a source that did not answer. gutendex
/// computes a cold question by `mime_type` before it sends the first byte,
/// at times for longer than every attempt of one question together, and has
/// the answer at hand afterwards. No surface waits for that: the failure
/// shows at once, and the same question goes out once more.
nonisolated enum CatalogLaterAsk {
    /// How long after the failure the question goes out again.
    static let pause: Duration = .seconds(60)

    static func wait() async throws { try await Task.sleep(for: pause) }

    /// Whether the later question is due: Gutenberg did not answer, nothing
    /// is under way, it was not asked later already, and there is a network.
    static func isDue(source: CatalogSource, failed: Bool, busy: Bool, asked: Bool = false, online: Bool = true) -> Bool {
        source == .gutenberg && failed && !busy && !asked && online
    }

    /// Waits the pause of an open page and asks, unless the wait was
    /// cancelled or the source was switched off meanwhile.
    @MainActor
    static func run(pause: @MainActor () async throws -> Void = { try await wait() },
                    allowed: @MainActor () -> Bool, ask: @MainActor () -> Void) async {
        do {
            try await pause()
        } catch {
            // bearable, because only a cancelled wait throws, and its page is gone
            return
        }
        guard !Task.isCancelled, allowed() else { return }
        ask()
    }
}
