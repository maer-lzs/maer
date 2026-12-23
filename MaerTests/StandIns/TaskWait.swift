// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing

/// The wait of a witness on a task the model keeps. A wait on an optional
/// task returns at once when there is none, and a witness that checks
/// afterwards that nothing happened then passes without having waited.
enum TaskWait {
    /// Requires the task, then waits for it.
    static func required<T: Sendable>(_ task: Task<T, Never>?, _ what: String,
                                      sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let task = try #require(task, Comment(rawValue: "the precondition: \(what) exists"), sourceLocation: sourceLocation)
        _ = await task.value
    }

    /// Whether the task ends within the time, without waiting past it for
    /// one that never ends.
    @MainActor
    static func ends<T: Sendable>(_ task: Task<T, Never>, within seconds: Double) async -> Bool {
        let ended = Ended()
        let watcher = Task { @MainActor in _ = await task.value; ended.value = true }
        let deadline = Date().addingTimeInterval(seconds)
        while !ended.value, Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        if !ended.value { watcher.cancel() }
        return ended.value
    }

    /// Whether the watched task has ended; written and read on the main actor.
    @MainActor
    final class Ended { var value = false }
}
#endif
