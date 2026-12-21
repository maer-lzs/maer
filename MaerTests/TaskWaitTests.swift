// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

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

struct TaskWaitTests {
    /// The lines that wait on an optional task without the helper and
    /// without a reason: `await … ?.value` at the end of a line, with no
    /// `// may be nil:` on the line or the line above.
    static func bareWaits(in text: String, file: String) -> [String] {
        let lines = text.components(separatedBy: "\n")
        var found: [String] = []
        for (index, line) in lines.enumerated() {
            let code = line.trimmingCharacters(in: .whitespaces)
            guard !code.hasPrefix("//"),
                  code.range(of: #"\bawait\b.*\?\.value$"#, options: .regularExpression) != nil else { continue }
            let reason = "// may be nil:"
            if line.contains(reason) || (index > 0 && lines[index - 1].contains(reason)) { continue }
            found.append("\(file):\(index + 1)")
        }
        return found
    }

    @Test("every wait on an optional task requires the task or says why it may be missing", .needsTheSources)
    func everyWaitRequiresItsTask() throws {
        var bare: [String] = []
        for file in SourceTree.files(under: SourceTree.root.appendingPathComponent("MaerTests")) where file.pathExtension == "swift" {
            bare += Self.bareWaits(in: try SourceTree.text(file), file: file.lastPathComponent)
        }
        #expect(bare.isEmpty, "\(bare.count) waits on an optional task without its precondition: \(bare)")
        // The reader sees what it should see.
        let wait = "await model.stopRound" + "?.value"
        #expect(Self.bareWaits(in: "func a() async {\n    \(wait)\n}", file: "a").count == 1)
        #expect(Self.bareWaits(in: "func a() async {\n    // may be nil: the case wants none\n    \(wait)\n}", file: "b").isEmpty)
        #expect(Self.bareWaits(in: "func a() async throws {\n    try await TaskWait.required(model.stopRound, \"the stop's round\")\n}", file: "c").isEmpty)
    }
}
#endif
