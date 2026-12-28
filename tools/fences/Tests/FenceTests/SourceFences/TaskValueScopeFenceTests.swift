// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A task-local value bound by a call without `await` can stand outside
    /// a task, in the tap of a button. On iOS 18 the app ends there as soon
    /// as an object of the main actor is freed inside: its isolated `deinit`
    /// opens a scope of its own, and the runtime frees the bound value as if
    /// it lay in that scope. Inside a task it does not happen.
    @Suite struct TaskValueScopeFenceTests {
        /// The one call without `await`, with what makes it certain: it runs
        /// in the task it stands in, or opens one.
        static let inATask = "let run: @MainActor () -> Void = { ServerHeaders.$attempt.withValue(attempt, operation: button) } "
            + "if withUnsafeCurrentTask(body: { $0 != nil }) { run() } else { Task { run() } }"

        static func outsideATask(in file: TreeFile) -> [String] {
            let text = file.squeezed.replacingOccurrences(of: inATask, with: "")
            return text.matches(of: #/(await )?[\w.]*\$\w+ ?\.withValue\b/#.wordBoundaryKind(.simple))
                .filter { $0.output.1 == nil }.map { String($0.output.0) }
        }

        @Test("no task-local value is bound where no task is certain")
        func everyBindingStandsInATask() throws {
            let offenders = [
                "func tap() { ServerHeaders.$attempt.withValue(lastTry, operation: button) }",
                "return try $pending.withValue(batch) { try body() }",
                "$pending\n    .withValue(nil) { body() }",
            ]
            try Fence.eachFile(Tree.shared.shipped(), offenders: offenders.map { TreeFile(path: "Sources/X.swift", text: $0) },
                               rule: Self.outsideATask)
        }

        @Test("a binding that is awaited, and the one inside its task, are no findings")
        func theReader() {
            let quiet = ["try await $stay.withValue(stay, operation: body)", "await TileDwell.$stay.withValue(nil) { }", Self.inATask]
            for text in quiet { #expect(Self.outsideATask(in: TreeFile(path: "Sources/X.swift", text: text)).isEmpty, "\(text)") }
        }
    }
}
