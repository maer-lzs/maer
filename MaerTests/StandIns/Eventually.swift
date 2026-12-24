// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing

/// The one wait of the tests for something that has no event to await: asks
/// again every few milliseconds until the condition holds. Past the limit it
/// records an issue at the caller, so nothing goes on as if it had held.
/// Whoever can await the thing itself (a task, a stream, a continuation) does
/// that instead.
@discardableResult
nonisolated func eventually(_ what: String, within limit: Duration = .seconds(10),
                            sourceLocation: SourceLocation = #_sourceLocation,
                            _ condition: () async -> Bool) async -> Bool {
    let held = await holds(within: limit, condition)
    if !held { Issue.record("not within \(limit): \(what)", sourceLocation: sourceLocation) }
    return held
}

/// The same wait for a measurement, whose question the condition is: it
/// answers and records nothing.
@discardableResult
nonisolated func holds(within limit: Duration, _ condition: () async -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let end = clock.now + limit
    while !(await condition()) {
        guard clock.now < end, !Task.isCancelled else { return false }
        // bearable, because a cancelled wait ends the loop above
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}
#endif
