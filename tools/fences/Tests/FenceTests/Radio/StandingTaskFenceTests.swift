// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A task of a view writes only its own answer: SwiftUI cancels the task
    /// of an old `id`, but a call that does not check the cancel returns and
    /// writes, and an old answer can land after the new one.
    @Suite struct StandingTaskFenceTests {
        /// The lines where a `.task(id:)` writes state after an `await`
        /// without `Task.isCancelled` or `checkCancellation` before it in the
        /// same task: `name = await …` or `name = try await …`.
        static func staleWrites(in file: TreeFile) -> [String] {
            let lines = file.code.components(separatedBy: "\n")
            var found: [String] = []
            for (start, line) in lines.enumerated() where line.contains(".task(id:") {
                var depth = 0
                var checked = false
                for index in start..<min(start + 60, lines.count) {
                    let current = lines[index]
                    depth += current.filter { $0 == "{" }.count - current.filter { $0 == "}" }.count
                    if current.contains("isCancelled") || current.contains("checkCancellation") { checked = true }
                    let trimmed = current.trimmingCharacters(in: .whitespaces)
                    if !checked, trimmed.firstMatch(of: #/^[A-Za-z_][\w.]* = (?:try )?await /#) != nil {
                        found.append("an answer after await may be older than the one on screen: \(trimmed)")
                    }
                    if index > start, depth <= 0 { break }
                }
            }
            return found
        }

        @Test("no task of a view writes its answer after await without asking whether it was cancelled")
        func everyTaskWritesOnlyItsOwnAnswer() throws {
            let wrong = ".task(id: token) {\n    groups = await Model.groupsOffMain(entries)\n}"
            let thrown = ".task(id: token) {\n    model.groups = try await Model.groups(entries)\n}"
            Fence.eachFile(try Tree.shared.sources(),
                           offenders: [wrong, thrown].map { TreeFile(path: "Sources/Views/Planted.swift", text: $0) },
                           rule: Self.staleWrites)
            let asked = ".task(id: token) {\n    let fresh = await Model.groups(entries)\n    if Task.isCancelled { return }\n    groups = fresh\n}"
            #expect(Self.staleWrites(in: TreeFile(path: "Sources/Views/Asked.swift", text: asked)).isEmpty,
                    "a task that asks is taken for one that does not")
        }
    }
}
